import 'package:flutter/material.dart';

import '../app_state.dart';

/// Полоска-превью ленты: 20 зон или палитра эффекта.
class StripPreview extends StatelessWidget {
  final List<Color> zones;
  final bool on;
  final double height;
  const StripPreview({super.key, required this.zones, this.on = true, this.height = 22});

  @override
  Widget build(BuildContext context) {
    final colors = zones.isEmpty ? [Colors.grey.shade800] : zones;
    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            for (final c in colors)
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  decoration: BoxDecoration(
                    color: on ? c : c.withValues(alpha: 0.12),
                    boxShadow: on ? [BoxShadow(color: c.withValues(alpha: 0.6), blurRadius: 10)] : null,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  final String text;
  const SectionTitle(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Colors.white70)),
      );
}

/// Слайдер яркости, который не даёт превысить лимит устройства.
class BrightnessSlider extends StatelessWidget {
  final int value;
  final int limit;
  final ValueChanged<int> onChanged;
  final ValueChanged<int>? onChangeEnd;
  const BrightnessSlider({super.key, required this.value, required this.limit, required this.onChanged, this.onChangeEnd});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.brightness_6, size: 20),
        Expanded(
          child: Slider(
            value: value.clamp(1, limit).toDouble(),
            min: 1,
            max: limit.toDouble(),
            divisions: limit > 1 ? limit - 1 : null,
            label: '$value%',
            onChanged: (v) => onChanged(v.round()),
            onChangeEnd: onChangeEnd == null ? null : (v) => onChangeEnd!(v.round()),
          ),
        ),
        SizedBox(width: 44, child: Text('$value%', textAlign: TextAlign.end)),
      ],
    );
  }
}

/// Предупреждение при подъёме лимита яркости выше безопасного.
Future<bool> confirmHighBrightness(BuildContext context, int value) async {
  if (value <= kSafeBrightness) return true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.warning_amber_rounded, color: Colors.amber),
      title: const Text('Высокая яркость'),
      content: Text(
        'Яркость выше $kSafeBrightness% сильно нагружает питание. '
        'Лента на 300 диодов на полной яркости может тянуть несколько ампер, '
        'а обычная зарядка от телефона даёт 1–2 А.\n\n'
        'Возможные последствия: мигание и сбои ленты, перегрев зарядки или проводов.\n\n'
        'Поставить $value%?',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Да, понимаю')),
      ],
    ),
  );
  return ok ?? false;
}
