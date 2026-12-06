import 'dart:async';
import 'dart:io';

import 'ble.dart';
import 'links.dart';
import 'zengge_protocol.dart';

/// Как подключаться к контроллеру.
enum LinkMode { auto, wifi, ble }

/// Один контроллер: выбирает канал (Wi-Fi или Bluetooth), отправляет команды,
/// читает состояние, переподключается и шлёт живые кадры с ограничением частоты.
class ZenggeDevice {
  String? host;
  String? bleId;
  LinkMode mode;
  final ZenggeProtocol proto = ZenggeProtocol();

  Link? _link;
  Future<void>? _connecting;
  final _parser = FrameParser();
  final _stateCtrl = StreamController<DeviceState>.broadcast();
  final _connCtrl = StreamController<bool>.broadcast();
  StreamSubscription? _inSub;
  DeviceState? lastState;
  bool _closed = false;
  Timer? _poll;

  Cmd? _pendingFrame;
  Timer? _frameTimer;
  DateTime _lastFrame = DateTime.fromMillisecondsSinceEpoch(0);

  ZenggeDevice({this.host, this.bleId, this.mode = LinkMode.auto});

  Stream<DeviceState> get states => _stateCtrl.stream;
  Stream<bool> get connection => _connCtrl.stream;
  bool get isConnected => _link?.isConnected ?? false;

  /// Через что подключены сейчас (null — не подключены).
  LinkKind? get activeKind => isConnected ? _link!.kind : null;

  bool get hasWifi => host != null && host!.isNotEmpty;
  bool get hasBle => bleId != null && bleId!.isNotEmpty && bleAvailableOnPlatform;

  List<LinkKind> get _order {
    switch (mode) {
      case LinkMode.wifi:
        return [if (hasWifi) LinkKind.wifi];
      case LinkMode.ble:
        return [if (hasBle) LinkKind.ble];
      case LinkMode.auto:
        return [if (hasWifi) LinkKind.wifi, if (hasBle) LinkKind.ble];
    }
  }

  Future<void> connect() {
    if (isConnected) return Future.value();
    return _connecting ??= _doConnect().whenComplete(() => _connecting = null);
  }

  Future<void> _doConnect() async {
    Object? lastError;
    for (final k in _order) {
      final link = k == LinkKind.wifi ? WifiLink(host!) : BleLink(bleId!);
      try {
        await link.connect();
        _attach(link);
        await link.send(proto.stateQuery());
        return;
      } catch (e) {
        lastError = e;
        try {
          await link.close();
        } catch (_) {}
      }
    }
    _connCtrl.add(false);
    throw lastError ?? const SocketException('Нет доступного канала связи');
  }

  void _attach(Link link) {
    _inSub?.cancel();
    _link = link;
    _inSub = link.incoming.listen((data) {
      for (final st in _parser.feed(data)) {
        lastState = st;
        _stateCtrl.add(st);
      }
    });
    link.done.then((_) {
      if (identical(_link, link)) {
        _link = null;
        _poll?.cancel();
        if (!_closed) _connCtrl.add(false);
      }
    });
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 15), (_) => queryState());
    _connCtrl.add(true);
  }

  /// Сменить способ подключения и переподключиться.
  Future<void> reconfigure({String? host, String? bleId, LinkMode? mode}) async {
    if (host != null) this.host = host;
    if (bleId != null) this.bleId = bleId;
    if (mode != null) this.mode = mode;
    final old = _link;
    _link = null;
    await old?.close();
    try {
      await connect();
    } catch (_) {}
  }

  /// Отправить команду, при необходимости переподключившись (одна попытка).
  Future<void> send(Cmd cmd) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await connect();
        await _link!.send(cmd);
        return;
      } catch (_) {
        final l = _link;
        _link = null;
        await l?.close();
        if (attempt == 1) rethrow;
        await Future.delayed(const Duration(milliseconds: 300));
      }
    }
  }

  Future<void> queryState() async {
    try {
      await send(proto.stateQuery());
    } catch (_) {}
  }

  /// Кадр для живого режима (цветомузыка, переходы, анимации).
  /// Лишние кадры отбрасываются, уходит только последний.
  void pushFrame(List<Hsv> zones) {
    _pendingFrame = proto.colors(zones, preview: true);
    final fps = _link?.maxFps ?? 20;
    final minGap = Duration(milliseconds: (1000 / fps).round());
    final since = DateTime.now().difference(_lastFrame);
    if (since >= minGap) {
      _flushFrame();
    } else {
      _frameTimer ??= Timer(minGap - since, _flushFrame);
    }
  }

  void _flushFrame() {
    _frameTimer = null;
    final f = _pendingFrame;
    _pendingFrame = null;
    if (f == null) return;
    _lastFrame = DateTime.now();
    send(f).catchError((_) {});
  }

  Future<void> close() async {
    _closed = true;
    _poll?.cancel();
    _frameTimer?.cancel();
    await _inSub?.cancel();
    await _link?.close();
    _link = null;
    await _stateCtrl.close();
    await _connCtrl.close();
  }
}

/// Найденный в сети контроллер.
class DiscoveredDevice {
  final String ip;
  final String mac;
  final String model;
  const DiscoveredDevice(this.ip, this.mac, this.model);
}

/// Поиск контроллеров в Wi-Fi сети: широковещательный UDP на порт 48899.
Future<List<DiscoveredDevice>> discoverDevices({Duration timeout = const Duration(seconds: 3)}) async {
  final found = <String, DiscoveredDevice>{};
  RawDatagramSocket? sock;
  try {
    sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    sock.broadcastEnabled = true;
    final msg = 'HF-A11ASSISTHREAD'.codeUnits;
    final targets = <InternetAddress>{InternetAddress('255.255.255.255')};
    for (final iface in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in iface.addresses) {
        final p = a.address.split('.');
        if (p.length == 4 && !a.isLoopback) {
          targets.add(InternetAddress('${p[0]}.${p[1]}.${p[2]}.255'));
        }
      }
    }
    sock.listen((e) {
      if (e != RawSocketEvent.read) return;
      final dg = sock!.receive();
      if (dg == null) return;
      final text = String.fromCharCodes(dg.data.where((b) => b >= 32 && b < 127));
      final parts = text.split(',');
      if (parts.length >= 3 && parts[1].length >= 12) {
        found[parts[1]] = DiscoveredDevice(parts[0], parts[1], parts[2]);
      }
    });
    for (var i = 0; i < 3; i++) {
      for (final t in targets) {
        try {
          sock.send(msg, t, 48899);
        } catch (_) {}
      }
      await Future.delayed(const Duration(milliseconds: 400));
    }
    await Future.delayed(timeout);
  } finally {
    sock?.close();
  }
  return found.values.toList();
}
