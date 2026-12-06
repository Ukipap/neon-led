import 'dart:async';
import 'dart:io';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'links.dart';
import 'zengge_protocol.dart';

// Bluetooth LE для контроллеров Zengge.
// Сервис FFFF, запись в FF01, уведомления из FF02.
// Библиотека flutter_blue_plus: лицензия FlutterBluePlus, бесплатно
// для личного использования (License.nonprofit).

final _service = Guid('0000ffff-0000-1000-8000-00805f9b34fb');
final _writeChar = Guid('0000ff01-0000-1000-8000-00805f9b34fb');
final _notifyChar = Guid('0000ff02-0000-1000-8000-00805f9b34fb');

/// Есть ли Bluetooth на этой платформе в принципе.
bool get bleAvailableOnPlatform =>
    Platform.isAndroid || Platform.isMacOS || Platform.isIOS || Platform.isWindows || Platform.isLinux;

Future<bool> bleReady() async {
  if (!bleAvailableOnPlatform) return false;
  try {
    if (!await FlutterBluePlus.isSupported) return false;
    final st = await FlutterBluePlus.adapterState
        .where((s) => s != BluetoothAdapterState.unknown)
        .first
        .timeout(const Duration(seconds: 3), onTimeout: () => BluetoothAdapterState.unknown);
    return st == BluetoothAdapterState.on;
  } catch (_) {
    return false;
  }
}

class BleLink implements Link {
  final String remoteId;
  final _codec = BleCodec();
  final _in = StreamController<List<int>>.broadcast();
  BluetoothDevice? _dev;
  BluetoothCharacteristic? _tx;
  StreamSubscription? _rxSub, _connSub;
  Completer<void> _done = Completer<void>();
  bool _connected = false;
  Future<void> _writing = Future.value();

  BleLink(this.remoteId);

  @override
  LinkKind get kind => LinkKind.ble;
  @override
  Stream<List<int>> get incoming => _in.stream;
  @override
  Future<void> get done => _done.future;
  @override
  bool get isConnected => _connected;
  @override
  int get maxFps => 12;

  @override
  Future<void> connect() async {
    if (_connected) return;
    final dev = BluetoothDevice.fromId(remoteId);
    _dev = dev;
    await dev.connect(
      license: License.nonprofit,
      timeout: const Duration(seconds: 8),
      mtu: Platform.isAndroid ? 512 : null,
    );
    final services = await dev.discoverServices();
    final svc = services.firstWhere((s) => s.uuid == _service, orElse: () => throw const SocketException('Нет сервиса FFFF'));
    final tx = svc.characteristics.firstWhere((c) => c.uuid == _writeChar);
    final rx = svc.characteristics.firstWhere((c) => c.uuid == _notifyChar);
    _tx = tx;
    await rx.setNotifyValue(true);
    _rxSub = rx.onValueReceived.listen((v) {
      final p = BleCodec.decode(v);
      if (p.isNotEmpty) _in.add(p);
    });
    _done = Completer<void>();
    _connSub = dev.connectionState.listen((s) {
      if (s == BluetoothConnectionState.disconnected) _drop();
    });
    _connected = true;
  }

  void _drop() {
    _connected = false;
    _rxSub?.cancel();
    _connSub?.cancel();
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> send(Cmd cmd) {
    final tx = _tx;
    if (!_connected || tx == null) return Future.error(const SocketException('Нет соединения по Bluetooth'));
    final bytes = _codec.encode(cmd);
    // Записи по BLE идут строго по очереди.
    final noResp = tx.properties.writeWithoutResponse;
    _writing = _writing.catchError((_) {}).then((_) => tx.write(bytes, withoutResponse: noResp));
    return _writing;
  }

  @override
  Future<void> close() async {
    _drop();
    try {
      await _dev?.disconnect();
    } catch (_) {}
  }
}

/// Найденный по Bluetooth контроллер.
class BleFound {
  final String remoteId;
  final String name;

  /// MAC из рекламного пакета (обычно совпадает с Wi-Fi MAC или на 1 больше).
  final String? mac;
  final int? productId;
  const BleFound(this.remoteId, this.name, this.mac, this.productId);
}

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

/// Ищет контроллеры Zengge по Bluetooth.
Future<List<BleFound>> scanBle({Duration timeout = const Duration(seconds: 4)}) async {
  if (!await bleReady()) return const [];
  final found = <String, BleFound>{};
  final sub = FlutterBluePlus.onScanResults.listen((results) {
    for (final r in results) {
      final ad = r.advertisementData;
      final name = ad.advName.isNotEmpty ? ad.advName : r.device.platformName;
      List<int>? data;
      ad.manufacturerData.forEach((id, v) {
        if (id >= 0x5A00 && id <= 0x5CFF && v.length >= 10) data = v;
      });
      ad.serviceData.forEach((uuid, v) {
        final u = uuid.str128.toLowerCase();
        if ((u.startsWith('00005a') || u.startsWith('00005b') || u.startsWith('00005c')) && v.length >= 10) data ??= v;
      });
      final byName = name.startsWith('LEDnet') || name.startsWith('IOTWF') || name.startsWith('IOTB');
      if (data == null && !byName) continue;
      final d = data;
      found[r.device.remoteId.str] = BleFound(
        r.device.remoteId.str,
        name.isEmpty ? 'Zengge BLE' : name,
        d != null ? _hex(d.sublist(2, 8)) : null,
        d != null ? (d[8] << 8) | d[9] : null,
      );
    }
  });
  try {
    await FlutterBluePlus.startScan(timeout: timeout);
    await FlutterBluePlus.isScanning.where((s) => !s).first;
  } catch (_) {
  } finally {
    await sub.cancel();
  }
  return found.values.toList();
}

/// Совпадает ли MAC из Bluetooth с Wi-Fi MAC (точно или отличается на 1-2 в последнем байте).
bool macMatches(String? bleMac, String wifiMac) {
  if (bleMac == null || bleMac.length != 12 || wifiMac.length != 12) return false;
  final a = bleMac.toUpperCase(), b = wifiMac.toUpperCase();
  if (a == b) return true;
  if (a.substring(0, 10) != b.substring(0, 10)) return false;
  final d = int.parse(a.substring(10), radix: 16) - int.parse(b.substring(10), radix: 16);
  return d.abs() <= 2;
}
