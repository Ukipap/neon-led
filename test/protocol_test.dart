import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neon/protocol/ble.dart';
import 'package:neon/protocol/zengge_protocol.dart';
import 'package:neon/scenes_data.dart';

int sum(List<int> b) => b.fold(0, (a, x) => a + x) & 0xFF;

void main() {
  test('упаковка тона и насыщенности как в документации (тон 151, нас. 100 -> 4B E4)', () {
    expect(const Hsv(151, 100, 100).packed, [0x4B, 0xE4]);
    expect(const Hsv(240, 100, 100).packed, [0x78, 0x64]);
    final u = Hsv.unpack(0x4B, 0xE4, 100);
    expect([u.h, u.s], [151, 100]);
  });

  test('обёртка: заголовок, длина и контрольная сумма', () {
    final p = ZenggeProtocol();
    final msg = WifiCodec().encode(p.colors([const Hsv(240, 100, 100)]));
    expect(msg.sublist(0, 6), [0xB0, 0xB1, 0xB2, 0xB3, 0x00, 0x01]);
    expect(msg[6], 2); // версия для команд E0/E1
    final len = (msg[8] << 8) | msg[9];
    expect(len, msg.length - 11);
    expect(msg.last, sum(msg.sublist(0, msg.length - 1)));
    expect(msg.sublist(10, 17), [0xE1, 0x03, 0x00, 0x14, 0x00, 0x00, 20]);
    expect(msg.sublist(17, 21), [0xA1, 0x78, 0x64, 100]);
    expect(msg.sublist(msg.length - 5, msg.length - 1), [0xA1, 0x78, 0x64, 100]);
    expect(len, 7 + 20 * 4);
  });

  test('цвета растягиваются на 20 зон', () {
    final z = ZenggeProtocol.spreadZones(const [Hsv(0, 100, 100), Hsv(120, 100, 100)]);
    expect(z.length, 20);
    expect(z.take(10).every((x) => x.h == 0), true);
    expect(z.skip(10).every((x) => x.h == 120), true);
  });

  test('статичная команда питания совпадает с проверенной на устройстве', () {
    expect(ZenggeProtocol().power(true).payload, [0x71, 0x23, 0x0F, 0xA3]);
    expect(ZenggeProtocol().power(false).payload, [0x71, 0x24, 0x0F, 0xA4]);
    expect(WifiCodec().encode(ZenggeProtocol().power(true)), [0x71, 0x23, 0x0F, 0xA3]);
  });

  test('сцена Party: байты как в рабочем тесте на контроллере', () {
    final s = kScenes.firstWhere((x) => x.id == 2);
    final msg = WifiCodec().encode(ZenggeProtocol().scene(
      performMode: s.performMode, otherMode: s.otherMode, direction: s.direction,
      density: s.density, speed: 50, brightness: 100, palette: s.palette,
    ));
    final payload = msg.sublist(10, msg.length - 1);
    expect(payload.sublist(0, 15), [0xE1, 0x01, 0x00, 0x64, 0x03, 0x00, 0x01, 0x64, 0x32, 0x00, 0xA1, 0, 0, 0, 5]);
    expect(payload.sublist(15, 19), [0xA1, 0x0C, 0x64, 0x64]);
  });

  test('разбор реального ответа контроллера', () {
    final f = 'ea 81 01 00 77 09 23 25 6e 50 f0 b4 64 64 00 00 01 00 64 00 00 00 80 03 00 00 00'
        .split(' ')
        .map((x) => int.parse(x, radix: 16))
        .toList();
    final st = FrameParser().feed([0xB0, 0x00, ...f]).single;
    expect(st.product, 119);
    expect(st.on, true);
    expect(st.mode, 0x25);
    expect(st.color.s, 100);
    expect(st.icType, 1);
    expect(st.pointsPerSegment, 100);
    expect(st.segments, 3);
    expect(st.totalPoints, 300);
  });

  test('калибровка: R->синий, G->красный, B->зелёный', () {
    const m = ChannelMap([2, 0, 1]);
    final sent = m.apply(const Color(0xFFFF0000));
    expect([(sent.r * 255).round(), (sent.g * 255).round(), (sent.b * 255).round()], [0, 255, 0]);
    expect(ChannelMap.decode(m.encode()).shownFor, [2, 0, 1]);
  });

  test('в таблице 77 сцен', () => expect(kScenes.length, 77));

  test('Bluetooth: обёртка запроса состояния как в документации', () {
    final b = BleCodec().encode(ZenggeProtocol().stateQuery());
    expect(b, [0x00, 0x01, 0x80, 0x00, 0x00, 0x04, 0x05, 0x0A, 0x81, 0x8A, 0x8B, 0x96]);
    final c = BleCodec().encode(ZenggeProtocol().colors([const Hsv(0, 100, 100)]));
    expect(c[7], 0x0B);
    expect((c[4] << 8) | c[5], c.length - 8);
  });

  test('Bluetooth: разбор двоичного и JSON-ответа', () {
    final bin = BleCodec.decode([0x00, 0x05, 0x80, 0x00, 0x00, 0x02, 0x03, 0x0A, 0xEA, 0x81]);
    expect(bin, [0xEA, 0x81]);
    final json = '{"code":0,"payload":"EA8101"}'.codeUnits;
    expect(BleCodec.decode([0x00, 0x05, 0x80, 0x00, 0x00, json.length, json.length + 1, 0x0A, ...json]), [0xEA, 0x81, 0x01]);
  });

  test('совпадение MAC Bluetooth и Wi-Fi', () {
    expect(macMatches('0865F0B57CC6', '0865F0B57CC6'), true);
    expect(macMatches('0865F0B57CC7', '0865F0B57CC6'), true);
    expect(macMatches('0865F0B57CD0', '0865F0B57CC6'), false);
    expect(macMatches(null, '0865F0B57CC6'), false);
  });
}
