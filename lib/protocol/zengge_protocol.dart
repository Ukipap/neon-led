// Протокол Wi-Fi контроллеров Zengge / SurpLife, «сегментное» семейство
// (Symphony USB, продукт 119). Порт 5577, TCP.
//
// Разбор команд E0/E1 основан на документации проекта lednetwf_ble
// (MIT License, https://github.com/8none1/lednetwf_ble) и проверен
// на реальном контроллере.

import 'dart:typed_data';
import 'dart:ui' show Color;

/// Программная калибровка цветов.
/// shownFor[i] — какой канал (0=R, 1=G, 2=B) лента показывает,
/// когда мы шлём чистый канал i.
class ChannelMap {
  final List<int> shownFor;
  const ChannelMap([this.shownFor = const [0, 1, 2]]);

  bool get isIdentity => shownFor[0] == 0 && shownFor[1] == 1 && shownFor[2] == 2;

  /// Цвет, который нужно отправить, чтобы лента показала [desired].
  Color apply(Color desired) {
    if (isIdentity) return desired;
    final d = [(desired.r * 255).round(), (desired.g * 255).round(), (desired.b * 255).round()];
    final s = [d[shownFor[0]], d[shownFor[1]], d[shownFor[2]]];
    return Color.fromARGB(255, s[0], s[1], s[2]);
  }

  String encode() => shownFor.join(',');
  static ChannelMap decode(String? s) {
    if (s == null) return const ChannelMap();
    final p = s.split(',').map(int.tryParse).toList();
    if (p.length != 3 || p.any((x) => x == null) || p.toSet().length != 3) return const ChannelMap();
    return ChannelMap(p.cast<int>());
  }
}

int _sum(List<int> b) => b.fold(0, (a, x) => a + x) & 0xFF;

/// Цвет в виде, который понимает контроллер: тон 0-360, насыщенность 0-100,
/// яркость 0-100.
class Hsv {
  final int h;
  final int s;
  final int v;
  const Hsv(this.h, this.s, this.v);

  factory Hsv.fromColor(Color c, {int? value}) {
    final r = (c.r * 255).round(), g = (c.g * 255).round(), b = (c.b * 255).round();
    final mx = [r, g, b].reduce((a, x) => a > x ? a : x);
    final mn = [r, g, b].reduce((a, x) => a < x ? a : x);
    final d = mx - mn;
    double h = 0;
    if (d != 0) {
      if (mx == r) {
        h = 60 * (((g - b) / d) % 6);
      } else if (mx == g) {
        h = 60 * (((b - r) / d) + 2);
      } else {
        h = 60 * (((r - g) / d) + 4);
      }
    }
    if (h < 0) h += 360;
    final s = mx == 0 ? 0 : (d / mx * 100).round();
    final v = value ?? (mx / 255 * 100).round();
    return Hsv(h.round() % 360, s.clamp(0, 100), v.clamp(0, 100));
  }

  /// (hue << 7) | sat, два байта big-endian.
  List<int> get packed {
    final p = ((h % 361) << 7) | s.clamp(0, 100);
    return [(p >> 8) & 0xFF, p & 0xFF];
  }

  static Hsv unpack(int hi, int lo, int v) =>
      Hsv(((hi << 1) | (lo >> 7)) % 361, lo & 0x7F, v);

  Color toColor() {
    final hh = h / 60.0, ss = s / 100.0, vv = v / 100.0;
    final c = vv * ss, x = c * (1 - ((hh % 2) - 1).abs()), m = vv - c;
    double r = 0, g = 0, b = 0;
    if (hh < 1) {
      r = c; g = x;
    } else if (hh < 2) {
      r = x; g = c;
    } else if (hh < 3) {
      g = c; b = x;
    } else if (hh < 4) {
      g = x; b = c;
    } else if (hh < 5) {
      r = x; b = c;
    } else {
      r = c; b = x;
    }
    return Color.fromARGB(255, ((r + m) * 255).round(), ((g + m) * 255).round(), ((b + m) * 255).round());
  }
}

/// Команда контроллеру до упаковки в транспорт.
class Cmd {
  final List<int> payload;

  /// По Wi-Fi: true — в обёртке b0 b1 b2 b3, false — как есть.
  final bool wifiWrapped;

  /// Ждём ли ответ (для Bluetooth это cmdId 0x0A вместо 0x0B).
  final bool expectsReply;

  const Cmd(this.payload, {this.wifiWrapped = true, this.expectsReply = false});
}

/// Упаковка для Wi-Fi (TCP 5577).
class WifiCodec {
  int _counter = 0;

  /// Обёртка: `b0 b1 b2 b3 00 01 ver counter len payload checksum`.
  /// Команды E0/E1 идут с ver = 2.
  Uint8List wrap(List<int> payload, {int version = 2}) {
    _counter = (_counter + 1) & 0xFF;
    final msg = <int>[
      0xB0, 0xB1, 0xB2, 0xB3, 0x00, 0x01,
      version, _counter,
      (payload.length >> 8) & 0xFF, payload.length & 0xFF,
      ...payload,
    ];
    msg.add(_sum(msg));
    return Uint8List.fromList(msg);
  }

  Uint8List encode(Cmd c) => c.wifiWrapped ? wrap(c.payload) : Uint8List.fromList(c.payload);
}

/// Упаковка для Bluetooth LE (сервис FFFF, запись FF01, уведомления FF02).
/// Формат транспорта версии 0 из документации lednetwf_ble.
class BleCodec {
  int _seq = 0;

  Uint8List encode(Cmd c) {
    _seq = (_seq + 1) & 0xFF;
    final n = c.payload.length;
    return Uint8List.fromList([
      0x00, _seq, 0x80, 0x00,
      (n >> 8) & 0xFF, n & 0xFF,
      (n + 1) & 0xFF,
      c.expectsReply ? 0x0A : 0x0B,
      ...c.payload,
    ]);
  }

  /// Достаёт полезные данные из уведомления: снимает заголовок,
  /// разворачивает JSON вида {"code":0,"payload":"EA81..."}.
  static List<int> decode(List<int> data) {
    if (data.length < 8) return const [];
    final headerLen = (data[0] & 0x03) == 1 ? 9 : 8;
    if (data.length <= headerLen) return const [];
    final payload = data.sublist(headerLen);
    if (payload.first == 0x7B || payload.first == 0x5B) {
      final text = String.fromCharCodes(payload);
      final m = RegExp(r'"payload"\s*:\s*"([0-9A-Fa-f]+)"').firstMatch(text);
      if (m == null) return const [];
      final hex = m.group(1)!;
      return [for (var i = 0; i + 1 < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
    }
    return payload;
  }
}

class ZenggeProtocol {
  /// Запрос состояния.
  Cmd stateQuery() => const Cmd([0x81, 0x8A, 0x8B, 0x96], wifiWrapped: false, expectsReply: true);

  /// Вкл/выкл (проверено на устройстве).
  Cmd power(bool on) {
    final b = [0x71, on ? 0x23 : 0x24, 0x0F];
    return Cmd([...b, _sum(b)], wifiWrapped: false);
  }

  /// Число зон в команде E1 03. Контроллер ждёт ровно 20 записей:
  /// с одной записью он красит только начало ленты (проверено на устройстве).
  static const int zoneCount = 20;

  /// Растягивает список цветов на 20 зон.
  static List<Hsv> spreadZones(List<Hsv> zones) {
    if (zones.isEmpty) return List.filled(zoneCount, const Hsv(0, 0, 0));
    return List.generate(zoneCount, (i) => zones[i * zones.length ~/ zoneCount]);
  }

  /// Статичный цвет или до 20 зон (E1 03).
  /// [preview] = true — быстрый режим без сохранения, для потока кадров.
  Cmd colors(List<Hsv> zones, {bool preview = false}) {
    final list = spreadZones(zones.take(zoneCount).toList());
    final p = <int>[0xE1, 0x03, preview ? 0x01 : 0x00, 0x14, 0x00, 0x00, list.length];
    for (final z in list) {
      p.addAll([0xA1, ...z.packed, z.v.clamp(0, 100)]);
    }
    return Cmd(p);
  }

  /// Встроенная сцена (E1 01).
  Cmd scene({
    required int performMode,
    required int otherMode,
    required int direction,
    required int density,
    required int speed,
    required int brightness,
    required List<List<int>> palette, // [hs_hi, hs_lo, V]
  }) {
    final p = <int>[
      0xE1, 0x01, 0x00,
      brightness.clamp(1, 100), performMode, otherMode, direction,
      density.clamp(0, 100), speed.clamp(1, 100), 0x00,
      0xA1, 0x00, 0x00, 0x00,
      palette.length,
    ];
    for (final c in palette) {
      p.addAll([0xA1, c[0], c[1], c[2]]);
    }
    return Cmd(p);
  }

  /// Музыка со встроенного микрофона (E1 05).
  Cmd micMusic({
    required bool on,
    required int musicType,
    required int brightness,
    required int sensitivity,
    List<Hsv>? palette,
  }) {
    final pal = palette ??
        const [Hsv(0, 100, 100), Hsv(300, 100, 100), Hsv(240, 100, 100), Hsv(180, 100, 100), Hsv(120, 100, 100), Hsv(60, 100, 100)];
    final p = <int>[
      0xE1, 0x05, on ? 0x01 : 0x00, brightness.clamp(0, 100), musicType, 0x00, 0x00, sensitivity.clamp(0, 100),
      ...List.filled(16, 0), 0x00,
      0xA1, 0x00, 0x00, 0x00, pal.length,
    ];
    for (final c in pal) {
      p.addAll([0xA1, ...c.packed, c.v]);
    }
    return Cmd(p);
  }

  /// Сохранить число диодов и сегментов (E0 14, режим 01).
  Cmd ledCount(int pointsPerSegment, int segments) => Cmd([
        0xE0, 0x14, 0x01, 0x00,
        (pointsPerSegment >> 8) & 0xFF, pointsPerSegment & 0xFF,
        segments & 0xFF, 0x00,
      ]);

  /// Сохранить тип чипа (E0 14, режим 00). Экспериментально.
  Cmd icType(int ic, int pointsPerSegment, int segments, int wiring) => Cmd([
        0xE0, 0x14, 0x00, ic & 0xFF,
        (pointsPerSegment >> 8) & 0xFF, pointsPerSegment & 0xFF,
        segments & 0xFF, wiring & 0xFF,
      ]);
}

/// Разобранное состояние из ответа EA 81.
class DeviceState {
  final int product;
  final int version;
  final bool on;
  final int mode; // 0x24 — статика, 0x25 — сцена и т.д.
  final int modeValue;
  final int speed;
  final Hsv color;
  final int icType;
  final int pointsPerSegment;
  final int segments;
  final int wiring;

  const DeviceState({
    required this.product,
    required this.version,
    required this.on,
    required this.mode,
    required this.modeValue,
    required this.speed,
    required this.color,
    required this.icType,
    required this.pointsPerSegment,
    required this.segments,
    required this.wiring,
  });

  int get totalPoints => pointsPerSegment * (segments == 0 ? 1 : segments);
  bool get isStatic => mode == 0x24;
  bool get isScene => mode == 0x25;

  static DeviceState? parse(List<int> f) {
    if (f.length < 16 || f[0] != 0xEA || f[1] != 0x81) return null;
    int at(int i) => i < f.length ? f[i] : 0;
    return DeviceState(
      product: (at(3) << 8) | at(4),
      version: at(5),
      on: at(6) == 0x23,
      mode: at(7),
      modeValue: at(8),
      speed: at(9),
      color: Hsv.unpack(at(11), at(12), at(13)),
      icType: at(16),
      pointsPerSegment: (at(17) << 8) | at(18),
      segments: f.length > 23 ? at(23) : 1,
      wiring: at(26),
    );
  }
}

/// Собирает поток байтов от контроллера и выделяет из него кадры состояния.
class FrameParser {
  final _buf = <int>[];

  List<DeviceState> feed(List<int> data) {
    _buf.addAll(data);
    final out = <DeviceState>[];
    while (true) {
      final i = _indexOf(0xEA, 0x81);
      if (i < 0) {
        if (_buf.length > 1) _buf.removeRange(0, _buf.length - 1);
        break;
      }
      if (_buf.length - i < 27) {
        if (i > 0) _buf.removeRange(0, i);
        break;
      }
      final frame = _buf.sublist(i, i + 27);
      _buf.removeRange(0, i + 27);
      final s = DeviceState.parse(frame);
      if (s != null) out.add(s);
    }
    if (_buf.length > 4096) _buf.clear();
    return out;
  }

  int _indexOf(int a, int b) {
    for (var i = 0; i + 1 < _buf.length; i++) {
      if (_buf[i] == a && _buf[i + 1] == b) return i;
    }
    return -1;
  }
}
