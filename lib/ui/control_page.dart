import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';

import '../app_state.dart';
import '../main.dart';
import '../protocol/ble.dart';
import '../protocol/links.dart';
import '../protocol/zengge_device.dart';
import '../protocol/zengge_protocol.dart';
import '../scenes_data.dart';
import 'widgets.dart';

class ControlPage extends StatelessWidget {
  final Target Function(AppState) targetBuilder;
  const ControlPage({super.key, required this.targetBuilder});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = targetBuilder(app);
    final single = !t.isGroup && t.devices.length == 1;
    final d = t.devices.isNotEmpty ? t.devices.first : null;
    final on = t.devices.any((x) => x.state?.on ?? false);
    final tabs = [
      const Tab(icon: Icon(Icons.palette), text: 'Цвет'),
      const Tab(icon: Icon(Icons.auto_awesome), text: 'Эффекты'),
      const Tab(icon: Icon(Icons.graphic_eq), text: 'Музыка'),
      if (single) const Tab(icon: Icon(Icons.tune), text: 'Настройки'),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(t.title),
          actions: [
            IconButton(
              tooltip: 'Восстановить последнее',
              icon: const Icon(Icons.restore),
              onPressed: () async {
                await app.restoreLast(t);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Последнее состояние отправлено')));
                }
              },
            ),
            Switch(value: on, onChanged: (v) => app.setPower(t, v)),
            const SizedBox(width: 8),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(86),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: StripPreview(zones: d?.previewZones ?? const [], on: on, height: 16),
                ),
                TabBar(tabs: tabs),
              ],
            ),
          ),
        ),
        body: t.devices.isEmpty
            ? const Center(child: Text('В группе нет доступных устройств'))
            : TabBarView(
                children: [
                  _ColorTab(t),
                  _EffectsTab(t),
                  _MusicTab(t),
                  if (single) _SettingsTab(d!),
                ],
              ),
      ),
    );
  }
}

int _limitOf(Target t) => t.devices.map((d) => d.config.maxBrightness).reduce((a, b) => a < b ? a : b);

// ---------------------------------------------------------------- Цвет

class _ColorTab extends StatefulWidget {
  final Target t;
  const _ColorTab(this.t);
  @override
  State<_ColorTab> createState() => _ColorTabState();
}

class _ColorTabState extends State<_ColorTab> with AutomaticKeepAliveClientMixin {
  Color color = const Color(0xFF7C4DFF);
  int brightness = 50;
  Timer? _commit;

  static const whites = {
    'Тёплый': Color(0xFFFF9329),
    'Мягкий': Color(0xFFFFC58F),
    'Нейтральный': Color(0xFFFFE4CE),
    'Холодный': Color(0xFFC9E2FF),
  };

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final d = widget.t.devices.first;
    final last = d.config.last;
    if (last?.kind == 'color') {
      color = Color(last!.data['c'] as int);
      brightness = last.data['b'] as int;
    } else if (d.state != null) {
      color = Hsv(d.state!.color.h, d.state!.color.s, 100).toColor();
    }
    brightness = brightness.clamp(1, _limitOf(widget.t));
  }

  /// Пока палец двигается — живые кадры, через 400 мс тишины — сохранение.
  void _live(AppState app) {
    app.pushLive(widget.t, [color], brightness);
    _commit?.cancel();
    _commit = Timer(const Duration(milliseconds: 400), () => app.setColor(widget.t, color, brightness, fade: false));
  }

  void _apply(AppState app, Color c) {
    setState(() => color = c);
    app.setColor(widget.t, c, brightness);
  }

  @override
  void dispose() {
    _commit?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final app = AppScope.of(context);
    final limit = _limitOf(widget.t);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: ColorPicker(
            pickerColor: color,
            onColorChanged: (c) {
              setState(() => color = c.withValues(alpha: 1));
              _live(app);
            },
            paletteType: PaletteType.hueWheel,
            enableAlpha: false,
            labelTypes: const [],
            pickerAreaHeightPercent: 0.8,
            displayThumbColor: true,
            hexInputBar: false,
          ),
        ),
        BrightnessSlider(
          value: brightness,
          limit: limit,
          onChanged: (v) {
            setState(() => brightness = v);
            _live(app);
          },
        ),
        if (limit < 100)
          Text('Лимит яркости: $limit% (меняется в настройках)',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white38)),
        const SectionTitle('Белый'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in whites.entries)
              ActionChip(
                avatar: CircleAvatar(backgroundColor: e.value),
                label: Text(e.key),
                onPressed: () => _apply(app, e.value),
              ),
          ],
        ),
        const SectionTitle('Избранное'),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final f in app.favorites)
              GestureDetector(
                onTap: () => _apply(app, f),
                onLongPress: () => app.removeFavorite(f),
                child: CircleAvatar(radius: 20, backgroundColor: f),
              ),
            InkWell(
              customBorder: const CircleBorder(),
              onTap: () => app.addFavorite(color),
              child: const CircleAvatar(radius: 20, child: Icon(Icons.add)),
            ),
          ],
        ),
        if (app.favorites.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Долгое нажатие — удалить', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white38)),
          ),
        const SectionTitle('Плавность перехода'),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: Text('Нет')),
            ButtonSegment(value: 500, label: Text('0,5 с')),
            ButtonSegment(value: 1000, label: Text('1 с')),
            ButtonSegment(value: 2000, label: Text('2 с')),
          ],
          selected: {app.fadeMs},
          onSelectionChanged: (s) => app.setFade(s.first),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- Эффекты

class _EffectsTab extends StatefulWidget {
  final Target t;
  const _EffectsTab(this.t);
  @override
  State<_EffectsTab> createState() => _EffectsTabState();
}

class _EffectsTabState extends State<_EffectsTab> with AutomaticKeepAliveClientMixin {
  int speed = 60;
  int brightness = 60;
  int? current;
  String query = '';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final last = widget.t.devices.first.config.last;
    if (last?.kind == 'scene') {
      current = last!.data['id'] as int;
      speed = last.data['speed'] as int;
      brightness = last.data['b'] as int;
    }
    brightness = brightness.clamp(1, _limitOf(widget.t));
  }

  void _play(AppState app, SceneTemplate s) {
    setState(() => current = s.id);
    app.playScene(widget.t, s, speed: speed, brightness: brightness);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final app = AppScope.of(context);
    final list = kScenes.where((s) => query.isEmpty || s.name.toLowerCase().contains(query.toLowerCase())).toList();
    SceneTemplate? cur;
    for (final s in kScenes) {
      if (s.id == current) cur = s;
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(Icons.speed, size: 20),
                  Expanded(
                    child: Slider(
                      value: speed.toDouble(),
                      min: 1,
                      max: 100,
                      label: '$speed',
                      onChanged: (v) => setState(() => speed = v.round()),
                      onChangeEnd: (_) {
                        if (cur != null) _play(app, cur);
                      },
                    ),
                  ),
                  SizedBox(width: 44, child: Text('$speed', textAlign: TextAlign.end)),
                ],
              ),
              BrightnessSlider(
                value: brightness,
                limit: _limitOf(widget.t),
                onChanged: (v) => setState(() => brightness = v),
                onChangeEnd: (_) {
                  if (cur != null) _play(app, cur);
                },
              ),
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Поиск эффекта', isDense: true),
                onChanged: (v) => setState(() => query = v),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            itemCount: list.length,
            itemBuilder: (c, i) {
              final s = list[i];
              final sel = s.id == current;
              return Card(
                shape: sel
                    ? RoundedRectangleBorder(
                        side: BorderSide(color: Theme.of(context).colorScheme.primary, width: 2),
                        borderRadius: BorderRadius.circular(12),
                      )
                    : null,
                child: ListTile(
                  title: Text(s.name),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: StripPreview(
                      zones: s.palette.map((p) => Hsv.unpack(p[0], p[1], 100).toColor()).toList(),
                      height: 8,
                    ),
                  ),
                  trailing: sel ? const Icon(Icons.play_circle_fill) : const Icon(Icons.play_arrow),
                  onTap: () => _play(app, s),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- Музыка (микрофон контроллера)

const _musicRu = {
  'spectrum': 'Спектр',
  'lampStarBurstMusic': 'Звёздный взрыв (лампа)',
  'spectrumRebound': 'Спектр с отскоком',
  'spectrumLaunch': 'Спектр-запуск',
  'starBurstMusic': 'Энергия',
  'stroboScopic': 'Стробоскоп',
  'startFlash': 'Вспышка старта',
  'specificFlash': 'Прыжки',
  'brightnessChange': 'Пульс яркости',
  'drums': 'Барабаны',
  'flicker': 'Радость',
  'musicWater': 'Светлячки',
  'segmentedFlash': 'Прокрутка',
  'changeColor': 'Смена цвета',
  'meteorFireworks': 'Метеоры',
  'gradientMeteorFireworks': 'Градиентные метеоры',
  'bridgeFireworks': 'Фейерверк-мост',
  'monkeyFireworks': 'Фейерверк',
  'colorfulFlashes': 'Цветные вспышки',
  'staticColorfulStrobe': 'Цветной строб',
  'colorfulTwinklingStars': 'Мерцающие звёзды',
  'flowingColorStrobe': 'Бегущий строб',
  'flowingBetween': 'Перетекание',
  'singleColorFlashes': 'Одноцветные вспышки',
  'flowingColorStrobeFixed': 'Бегущий строб (стоп)',
  'colorfulTwinklingStarsFixed': 'Звёзды (стоп)',
};

class _MusicTab extends StatefulWidget {
  final Target t;
  const _MusicTab(this.t);
  @override
  State<_MusicTab> createState() => _MusicTabState();
}

class _MusicTabState extends State<_MusicTab> with AutomaticKeepAliveClientMixin {
  int sensitivity = 70;
  int brightness = 60;
  int? current;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final last = widget.t.devices.first.config.last;
    if (last?.kind == 'music') {
      current = last!.data['type'] as int;
      sensitivity = last.data['sens'] as int;
      brightness = last.data['b'] as int;
    }
    brightness = brightness.clamp(1, _limitOf(widget.t));
  }

  void _send(AppState app) {
    final c = current;
    if (c == null) return;
    app.setMicMusic(widget.t, musicType: c, sensitivity: sensitivity, brightness: brightness);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final app = AppScope.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Цветомузыка от встроенного микрофона контроллера. '
              'Режимы от микрофона телефона и звука компьютера появятся на следующих этапах.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
        Row(
          children: [
            const Icon(Icons.mic, size: 20),
            Expanded(
              child: Slider(
                value: sensitivity.toDouble(),
                min: 0,
                max: 100,
                label: 'Чувствительность $sensitivity',
                onChanged: (v) => setState(() => sensitivity = v.round()),
                onChangeEnd: (_) => _send(app),
              ),
            ),
            SizedBox(width: 44, child: Text('$sensitivity', textAlign: TextAlign.end)),
          ],
        ),
        BrightnessSlider(
          value: brightness,
          limit: _limitOf(widget.t),
          onChanged: (v) => setState(() => brightness = v),
          onChangeEnd: (_) => _send(app),
        ),
        const SizedBox(height: 8),
        for (final e in kMusicModes.entries)
          Card(
            child: ListTile(
              leading: CircleAvatar(radius: 14, child: Text('${e.key}', style: const TextStyle(fontSize: 12))),
              title: Text(_musicRu[e.value] ?? e.value),
              trailing: e.key == current ? const Icon(Icons.graphic_eq) : null,
              selected: e.key == current,
              onTap: () {
                setState(() => current = e.key);
                _send(app);
              },
            ),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () {
            setState(() => current = null);
            app.setColor(widget.t, const Color(0xFFFF9329), brightness, fade: false);
          },
          icon: const Icon(Icons.music_off),
          label: const Text('Выключить музыку (тёплый белый)'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- Настройки

class _SettingsTab extends StatefulWidget {
  final DeviceEntry d;
  const _SettingsTab(this.d);
  @override
  State<_SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<_SettingsTab> {
  late final TextEditingController name = TextEditingController(text: widget.d.config.name);
  late final TextEditingController perSeg =
      TextEditingController(text: '${widget.d.state?.pointsPerSegment ?? 100}');
  late final TextEditingController segs = TextEditingController(text: '${widget.d.state?.segments ?? 3}');

  static const icNames = {1: 'Common (RGB)', 2: 'Common RGBW'};

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final d = widget.d;
    final st = d.state;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: name,
          decoration: const InputDecoration(labelText: 'Название'),
          onSubmitted: (v) => app.rename(d.config.mac, v.trim()),
        ),
        const SizedBox(height: 8),
        Text(
          '${d.config.ip.isEmpty ? 'Без Wi-Fi' : 'IP ${d.config.ip}'} · MAC ${d.config.mac}\n'
          '${st == null ? 'Состояние ещё не получено' : 'Продукт ${st.product}, прошивка ${st.version}, диодов ${st.totalPoints}'}',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white54),
        ),
        const SectionTitle('Подключение'),
        SegmentedButton<LinkMode>(
          segments: [
            const ButtonSegment(value: LinkMode.auto, label: Text('Авто'), icon: Icon(Icons.autorenew)),
            ButtonSegment(
              value: LinkMode.wifi,
              label: const Text('Wi-Fi'),
              icon: const Icon(Icons.wifi),
              enabled: d.config.ip.isNotEmpty,
            ),
            ButtonSegment(
              value: LinkMode.ble,
              label: const Text('Bluetooth'),
              icon: const Icon(Icons.bluetooth),
              enabled: d.config.bleId != null && bleAvailableOnPlatform,
            ),
          ],
          selected: {d.config.linkMode},
          onSelectionChanged: (m) => app.setLinkMode(d, m.first),
        ),
        const SizedBox(height: 6),
        Text(
          [
            switch (d.activeKind) {
              LinkKind.wifi => 'Сейчас: Wi-Fi',
              LinkKind.ble => 'Сейчас: Bluetooth',
              null => 'Сейчас: нет связи',
            },
            if (d.config.bleId == null)
              'Bluetooth ещё не найден: нажми «Найти» на главном экране рядом с лентой.',
            if (d.config.linkMode == LinkMode.auto) 'Авто: Wi-Fi, а если он недоступен — Bluetooth.',
          ].join('\n'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white54),
        ),
        const SectionTitle('Лимит яркости'),
        Row(
          children: [
            Expanded(
              child: Slider(
                value: d.config.maxBrightness.toDouble(),
                min: 5,
                max: 100,
                divisions: 19,
                label: '${d.config.maxBrightness}%',
                onChanged: (v) async {
                  final val = v.round();
                  if (val > kSafeBrightness && d.config.maxBrightness <= kSafeBrightness) {
                    if (!await confirmHighBrightness(context, val)) return;
                  }
                  app.setMaxBrightness(d, val);
                },
              ),
            ),
            SizedBox(width: 48, child: Text('${d.config.maxBrightness}%', textAlign: TextAlign.end)),
          ],
        ),
        Text(
          'До $kSafeBrightness% — безопасно для обычной зарядки. Выше — с предупреждением.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white38),
        ),
        const SectionTitle('Лента'),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: perSeg,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Диодов в сегменте'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: segs,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Сегментов'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        FilledButton.tonal(
          onPressed: () async {
            final p = int.tryParse(perSeg.text) ?? 0, s = int.tryParse(segs.text) ?? 0;
            if (p < 1 || p > 1000 || s < 1 || s > 32) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Проверь числа')));
              return;
            }
            await app.saveLedCount(d, p, s);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Сохранено: ${p * s} диодов')));
            }
          },
          child: const Text('Сохранить количество диодов'),
        ),
        const SectionTitle('Тип чипа (экспериментально)'),
        DropdownButtonFormField<int>(
          initialValue: icNames.containsKey(st?.icType) ? st!.icType : null,
          items: [for (final e in icNames.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          hint: Text(st == null ? '—' : 'Сейчас: тип ${st.icType}'),
          onChanged: (v) async {
            if (v == null) return;
            await app.saveIcType(d, v);
            await Future.delayed(const Duration(milliseconds: 600));
            if (context.mounted) {
              final ok = d.state?.icType == v;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(ok ? 'Тип чипа изменён' : 'Контроллер не подтвердил смену. Поменяй в SurpLife.'),
              ));
            }
          },
        ),
        const SectionTitle('Калибровка цветов'),
        Text(
          d.config.channels.isIdentity ? 'Порядок цветов: как есть' : 'Включена программная калибровка',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: () => showDialog(context: context, builder: (_) => _CalibrationDialog(d, app)),
          icon: const Icon(Icons.colorize),
          label: const Text('Откалибровать'),
        ),
        const SizedBox(height: 24),
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
          onPressed: () async {
            await app.removeDevice(d.config.mac);
            if (context.mounted) Navigator.pop(context);
          },
          icon: const Icon(Icons.delete_outline),
          label: const Text('Удалить устройство из приложения'),
        ),
      ],
    );
  }
}

class _CalibrationDialog extends StatefulWidget {
  final DeviceEntry d;
  final AppState app;
  const _CalibrationDialog(this.d, this.app);
  @override
  State<_CalibrationDialog> createState() => _CalibrationDialogState();
}

class _CalibrationDialogState extends State<_CalibrationDialog> {
  int step = 0; // 0 — красный, 1 — зелёный, 2 — готово
  final shown = <int>[];
  static const names = ['Красный', 'Зелёный', 'Синий'];
  static const colors = [Colors.red, Colors.green, Colors.blue];

  @override
  void initState() {
    super.initState();
    widget.app.sendRawChannel(widget.d, 0);
  }

  void _pick(int ch) {
    shown.add(ch);
    if (step == 0) {
      setState(() => step = 1);
      widget.app.sendRawChannel(widget.d, 1);
    } else {
      final last = {0, 1, 2}.difference(shown.toSet()).first;
      final map = ChannelMap([shown[0], shown[1], last]);
      widget.app.setChannels(widget.d, map);
      setState(() => step = 2);
      widget.app.setZones(
        widget.app.targetFor(widget.d.config.mac),
        const [Colors.red, Colors.green, Colors.blue],
        50,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Калибровка'),
      content: step < 2
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Шаг ${step + 1} из 2. Каким цветом сейчас горит лента?'),
                const SizedBox(height: 12),
                for (var i = 0; i < 3; i++)
                  if (!shown.contains(i))
                    ListTile(
                      leading: CircleAvatar(backgroundColor: colors[i], radius: 12),
                      title: Text(names[i]),
                      onTap: () => _pick(i),
                    ),
              ],
            )
          : const Text('Готово. Лента должна показать три участка: красный, зелёный и синий, именно в этом порядке.'),
      actions: [
        if (step == 2)
          TextButton(
            onPressed: () {
              widget.app.setChannels(widget.d, const ChannelMap());
              Navigator.pop(context);
            },
            child: const Text('Сбросить'),
          ),
        FilledButton(onPressed: () => Navigator.pop(context), child: Text(step == 2 ? 'Готово' : 'Отмена')),
      ],
    );
  }
}
