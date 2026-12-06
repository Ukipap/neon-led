import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'protocol/ble.dart';
import 'protocol/links.dart';
import 'protocol/zengge_device.dart';
import 'protocol/zengge_protocol.dart';
import 'scenes_data.dart';

/// Яркость, выше которой приложение предупреждает о нагрузке на питание.
const int kSafeBrightness = 60;

/// Последняя отправленная команда — чтобы показать её и восстановить.
class LastCommand {
  final String kind; // color | zones | scene | music
  final Map<String, dynamic> data;
  const LastCommand(this.kind, this.data);
  Map<String, dynamic> toJson() => {'kind': kind, 'data': data};
  static LastCommand? fromJson(dynamic j) =>
      j is Map ? LastCommand(j['kind'] as String, Map<String, dynamic>.from(j['data'] as Map)) : null;
}

class DeviceConfig {
  String mac;
  String name;

  /// IP в Wi-Fi сети ('' — только Bluetooth).
  String ip;

  /// Идентификатор Bluetooth (MAC на Android, UUID на macOS), если найден.
  String? bleId;
  LinkMode linkMode;
  ChannelMap channels;
  int maxBrightness;
  LastCommand? last;

  DeviceConfig({
    required this.mac,
    required this.name,
    required this.ip,
    this.bleId,
    this.linkMode = LinkMode.auto,
    this.channels = const ChannelMap(),
    this.maxBrightness = kSafeBrightness,
    this.last,
  });

  Map<String, dynamic> toJson() => {
        'mac': mac,
        'name': name,
        'ip': ip,
        'bleId': bleId,
        'linkMode': linkMode.name,
        'channels': channels.encode(),
        'maxBrightness': maxBrightness,
        'last': last?.toJson(),
      };

  static DeviceConfig fromJson(Map<String, dynamic> j) => DeviceConfig(
        mac: j['mac'] as String,
        name: j['name'] as String,
        ip: (j['ip'] as String?) ?? '',
        bleId: j['bleId'] as String?,
        linkMode: LinkMode.values.firstWhere((m) => m.name == j['linkMode'], orElse: () => LinkMode.auto),
        channels: ChannelMap.decode(j['channels'] as String?),
        maxBrightness: (j['maxBrightness'] as int?) ?? kSafeBrightness,
        last: LastCommand.fromJson(j['last']),
      );
}

class DeviceGroup {
  String id;
  String name;
  List<String> macs;
  DeviceGroup(this.id, this.name, this.macs);
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'macs': macs};
  static DeviceGroup fromJson(Map<String, dynamic> j) =>
      DeviceGroup(j['id'] as String, j['name'] as String, List<String>.from(j['macs'] as List));
}

/// Устройство в приложении: настройки + соединение + последнее состояние.
class DeviceEntry {
  final DeviceConfig config;
  final ZenggeDevice conn;
  DeviceState? state;
  bool online = false;
  List<Color> previewZones = const [];
  DeviceEntry(this.config)
      : conn = ZenggeDevice(
          host: config.ip.isEmpty ? null : config.ip,
          bleId: config.bleId,
          mode: config.linkMode,
        );

  LinkKind? get activeKind => conn.activeKind;
}

/// Кому отправлять команды: одному устройству или группе.
class Target {
  final String title;
  final List<DeviceEntry> devices;
  final bool isGroup;
  const Target(this.title, this.devices, {this.isGroup = false});
}

class AppState extends ChangeNotifier {
  final Map<String, DeviceEntry> devices = {};
  final List<DeviceGroup> groups = [];
  List<Color> favorites = [];
  int fadeMs = 500;
  bool discovering = false;
  SharedPreferences? _prefs;
  final _subs = <StreamSubscription>[];

  Future<void> load() async {
    final p = _prefs = await SharedPreferences.getInstance();
    final raw = p.getString('devices');
    if (raw != null) {
      for (final j in (jsonDecode(raw) as List)) {
        _attach(DeviceConfig.fromJson(Map<String, dynamic>.from(j as Map)));
      }
    }
    final g = p.getString('groups');
    if (g != null) {
      groups.addAll((jsonDecode(g) as List).map((j) => DeviceGroup.fromJson(Map<String, dynamic>.from(j as Map))));
    }
    favorites = (p.getStringList('favorites') ?? [])
        .map((s) => Color(int.parse(s)))
        .toList();
    fadeMs = p.getInt('fadeMs') ?? 500;
    notifyListeners();
    for (final d in devices.values) {
      _connect(d);
    }
  }

  Future<void> _save() async {
    final p = _prefs;
    if (p == null) return;
    await p.setString('devices', jsonEncode(devices.values.map((d) => d.config.toJson()).toList()));
    await p.setString('groups', jsonEncode(groups.map((g) => g.toJson()).toList()));
    await p.setStringList('favorites', favorites.map((c) => c.toARGB32().toString()).toList());
    await p.setInt('fadeMs', fadeMs);
  }

  DeviceEntry _attach(DeviceConfig c) {
    final e = DeviceEntry(c);
    devices[c.mac] = e;
    _subs.add(e.conn.states.listen((s) {
      e.state = s;
      e.online = true;
      notifyListeners();
    }));
    _subs.add(e.conn.connection.listen((ok) {
      e.online = ok;
      notifyListeners();
    }));
    return e;
  }

  Future<void> _connect(DeviceEntry d) async {
    try {
      await d.conn.connect();
    } catch (_) {
      d.online = false;
      notifyListeners();
    }
  }

  // ---------- Поиск и список устройств ----------

  /// Поиск в Wi-Fi сети и по Bluetooth одновременно.
  /// Bluetooth-устройство с тем же MAC объединяется с Wi-Fi-записью.
  Future<int> discover() async {
    discovering = true;
    notifyListeners();
    var added = 0;
    try {
      final results = await Future.wait([
        discoverDevices().catchError((_) => <DiscoveredDevice>[]),
        scanBle().catchError((_) => <BleFound>[]),
      ]);
      final wifi = results[0] as List<DiscoveredDevice>;
      final ble = results[1] as List<BleFound>;

      for (final f in wifi) {
        // Уже есть такое устройство (в том числе найденное раньше по Bluetooth)?
        DeviceEntry? existing = devices[f.mac];
        existing ??= devices.values.where((d) => d.config.ip.isEmpty && macMatches(d.config.mac, f.mac)).firstOrNull;
        if (existing == null) {
          final e = _attach(DeviceConfig(mac: f.mac, name: 'Лента ${f.mac.substring(f.mac.length - 4)}', ip: f.ip));
          added++;
          _connect(e);
        } else if (existing.config.ip != f.ip) {
          existing.config.ip = f.ip;
          await existing.conn.reconfigure(host: f.ip);
        }
      }

      for (final b in ble) {
        final byId = devices.values.where((d) => d.config.bleId == b.remoteId).firstOrNull;
        if (byId != null) continue;
        final byMac = devices.values.where((d) => macMatches(b.mac, d.config.mac)).firstOrNull;
        if (byMac != null) {
          byMac.config.bleId = b.remoteId;
          await byMac.conn.reconfigure(bleId: b.remoteId);
        } else {
          final mac = b.mac ?? 'ble-${b.remoteId}';
          final e = _attach(DeviceConfig(mac: mac, name: b.name, ip: '', bleId: b.remoteId));
          added++;
          _connect(e);
        }
      }
      await _save();
    } finally {
      discovering = false;
      notifyListeners();
    }
    return added;
  }

  Future<void> setLinkMode(DeviceEntry d, LinkMode mode) async {
    d.config.linkMode = mode;
    await _save();
    notifyListeners();
    await d.conn.reconfigure(mode: mode);
    notifyListeners();
  }

  Future<void> addManual(String ip) async {
    final mac = 'manual-$ip';
    if (devices.containsKey(mac)) return;
    final e = _attach(DeviceConfig(mac: mac, name: 'Лента $ip', ip: ip));
    await _save();
    notifyListeners();
    _connect(e);
  }

  Future<void> removeDevice(String mac) async {
    final e = devices.remove(mac);
    await e?.conn.close();
    for (final g in groups) {
      g.macs.remove(mac);
    }
    await _save();
    notifyListeners();
  }

  Future<void> rename(String mac, String name) async {
    devices[mac]?.config.name = name;
    await _save();
    notifyListeners();
  }

  Future<void> saveGroup(DeviceGroup g) async {
    groups.removeWhere((x) => x.id == g.id);
    groups.add(g);
    await _save();
    notifyListeners();
  }

  Future<void> deleteGroup(String id) async {
    groups.removeWhere((g) => g.id == id);
    await _save();
    notifyListeners();
  }

  Target targetFor(String mac) {
    final d = devices[mac]!;
    return Target(d.config.name, [d]);
  }

  Target targetForGroup(DeviceGroup g) => Target(
        g.name,
        g.macs.map((m) => devices[m]).whereType<DeviceEntry>().toList(),
        isGroup: true,
      );

  // ---------- Избранное и настройки ----------

  Future<void> addFavorite(Color c) async {
    if (favorites.any((f) => f.toARGB32() == c.toARGB32())) return;
    favorites = [...favorites, c];
    await _save();
    notifyListeners();
  }

  Future<void> removeFavorite(Color c) async {
    favorites = favorites.where((f) => f.toARGB32() != c.toARGB32()).toList();
    await _save();
    notifyListeners();
  }

  Future<void> setFade(int ms) async {
    fadeMs = ms;
    await _save();
    notifyListeners();
  }

  Future<void> setMaxBrightness(DeviceEntry d, int v) async {
    d.config.maxBrightness = v.clamp(5, 100);
    await _save();
    notifyListeners();
  }

  Future<void> setChannels(DeviceEntry d, ChannelMap m) async {
    d.config.channels = m;
    await _save();
    notifyListeners();
  }

  // ---------- Управление ----------

  int _limit(DeviceEntry d, int brightness) => brightness.clamp(1, d.config.maxBrightness);

  Hsv _hsvFor(DeviceEntry d, Color c, int brightness) =>
      Hsv.fromColor(d.config.channels.apply(c), value: _limit(d, brightness));

  Future<void> _remember(DeviceEntry d, LastCommand cmd) async {
    d.config.last = cmd;
    await _save();
  }

  Future<void> setPower(Target t, bool on) async {
    await Future.wait(t.devices.map((d) async {
      await d.conn.send(d.conn.proto.power(on));
      await Future.delayed(const Duration(milliseconds: 150));
      await d.conn.queryState();
    }));
  }

  /// Статичный цвет, с плавным переходом от текущего.
  Future<void> setColor(Target t, Color color, int brightness, {bool fade = true}) async {
    await Future.wait(t.devices.map((d) async {
      final from = d.previewZones.isNotEmpty ? d.previewZones.first : null;
      if (fade && fadeMs > 0 && from != null) {
        await _fade(d, from, color, brightness);
      }
      d.previewZones = [color];
      notifyListeners();
      await d.conn.send(d.conn.proto.colors([_hsvFor(d, color, brightness)]));
      await _remember(d, LastCommand('color', {'c': color.toARGB32(), 'b': brightness}));
    }));
  }

  Future<void> _fade(DeviceEntry d, Color from, Color to, int brightness) async {
    final steps = (fadeMs / 50).round().clamp(2, 60);
    for (var i = 1; i < steps; i++) {
      final c = Color.lerp(from, to, i / steps)!;
      d.conn.pushFrame([_hsvFor(d, c, brightness)]);
      await Future.delayed(const Duration(milliseconds: 50));
    }
  }

  /// До 20 зон разными цветами.
  Future<void> setZones(Target t, List<Color> zones, int brightness) async {
    await Future.wait(t.devices.map((d) async {
      d.previewZones = zones;
      notifyListeners();
      await d.conn.send(d.conn.proto.colors(zones.map((c) => _hsvFor(d, c, brightness)).toList()));
      await _remember(d, LastCommand('zones', {'z': zones.map((c) => c.toARGB32()).toList(), 'b': brightness}));
    }));
  }

  /// Живой кадр (для анимаций и музыки): без сохранения в контроллер.
  void pushLive(Target t, List<Color> zones, int brightness) {
    for (final d in t.devices) {
      d.previewZones = zones;
      d.conn.pushFrame(zones.map((c) => _hsvFor(d, c, brightness)).toList());
    }
    notifyListeners();
  }

  Future<void> playScene(Target t, SceneTemplate s, {required int speed, required int brightness}) async {
    await Future.wait(t.devices.map((d) async {
      final palette = s.palette.map((p) {
        if (d.config.channels.isIdentity) return p;
        final c = Hsv.unpack(p[0], p[1], 100).toColor();
        final hsv = Hsv.fromColor(d.config.channels.apply(c), value: p[2]);
        return [...hsv.packed, p[2]];
      }).toList();
      d.previewZones = s.palette.map((p) => Hsv.unpack(p[0], p[1], 100).toColor()).toList();
      notifyListeners();
      await d.conn.send(d.conn.proto.scene(
            performMode: s.performMode,
            otherMode: s.otherMode,
            direction: s.direction,
            density: s.density,
            speed: speed,
            brightness: _limit(d, brightness),
            palette: palette,
          ));
      await _remember(d, LastCommand('scene', {'id': s.id, 'speed': speed, 'b': brightness}));
    }));
  }

  Future<void> setMicMusic(Target t, {required int musicType, required int sensitivity, required int brightness}) async {
    await Future.wait(t.devices.map((d) async {
      await d.conn.send(d.conn.proto.micMusic(
            on: true,
            musicType: musicType,
            brightness: _limit(d, brightness),
            sensitivity: sensitivity,
          ));
      await _remember(d, LastCommand('music', {'type': musicType, 'sens': sensitivity, 'b': brightness}));
    }));
  }

  /// Повторить последнюю команду (после перезагрузки, чужого приложения и т.п.).
  Future<void> restoreLast(Target t) async {
    for (final d in t.devices) {
      final l = d.config.last;
      if (l == null) continue;
      final single = Target(d.config.name, [d]);
      switch (l.kind) {
        case 'color':
          await setColor(single, Color(l.data['c'] as int), l.data['b'] as int, fade: false);
        case 'zones':
          await setZones(single, (l.data['z'] as List).map((v) => Color(v as int)).toList(), l.data['b'] as int);
        case 'scene':
          final s = kScenes.firstWhere((x) => x.id == l.data['id'], orElse: () => kScenes.first);
          await playScene(single, s, speed: l.data['speed'] as int, brightness: l.data['b'] as int);
        case 'music':
          await setMicMusic(single,
              musicType: l.data['type'] as int, sensitivity: l.data['sens'] as int, brightness: l.data['b'] as int);
      }
    }
  }

  Future<void> saveLedCount(DeviceEntry d, int perSegment, int segments) async {
    await d.conn.send(d.conn.proto.ledCount(perSegment, segments));
    await Future.delayed(const Duration(milliseconds: 400));
    await d.conn.queryState();
  }

  Future<void> saveIcType(DeviceEntry d, int ic) async {
    final s = d.state;
    await d.conn.send(d.conn.proto.icType(ic, s?.pointsPerSegment ?? 100, s?.segments ?? 3, s?.wiring ?? 1));
    await Future.delayed(const Duration(milliseconds: 400));
    await d.conn.queryState();
  }

  /// Чистый канал без калибровки — для мастера калибровки.
  Future<void> sendRawChannel(DeviceEntry d, int channel) async {
    final c = [const Color(0xFFFF0000), const Color(0xFF00FF00), const Color(0xFF0000FF)][channel];
    await d.conn.send(d.conn.proto.colors([Hsv.fromColor(c, value: _limit(d, 60))]));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    for (final d in devices.values) {
      d.conn.close();
    }
    super.dispose();
  }
}
