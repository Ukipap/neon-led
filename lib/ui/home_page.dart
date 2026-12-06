import 'package:flutter/material.dart';

import '../app_state.dart';
import '../main.dart';
import '../protocol/links.dart';
import 'control_page.dart';
import 'widgets.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final list = app.devices.values.toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Неон'),
        actions: [
          IconButton(
            tooltip: 'Добавить по IP',
            icon: const Icon(Icons.add_link),
            onPressed: () => _addManual(context, app),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: app.discovering
            ? null
            : () async {
                final n = await app.discover();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(n > 0 ? 'Найдено новых: $n' : 'Новых контроллеров не найдено')),
                  );
                }
              },
        icon: app.discovering
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.wifi_find),
        label: const Text('Найти'),
      ),
      body: list.isEmpty
          ? _Empty(onSearch: app.discover)
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              children: [
                const SectionTitle('Устройства'),
                for (final d in list) _DeviceCard(d),
                const SectionTitle('Группы'),
                for (final g in app.groups) _GroupCard(g),
                OutlinedButton.icon(
                  onPressed: list.length < 2 ? null : () => _editGroup(context, app, null),
                  icon: const Icon(Icons.group_add),
                  label: Text(list.length < 2 ? 'Группа — нужно 2+ устройства' : 'Создать группу'),
                ),
              ],
            ),
    );
  }

  Future<void> _addManual(BuildContext context, AppState app) async {
    final ctrl = TextEditingController(text: '192.168.0.');
    final ip = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Добавить по IP'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'IP-адрес контроллера'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text.trim()), child: const Text('Добавить')),
        ],
      ),
    );
    if (ip != null && RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(ip)) await app.addManual(ip);
  }
}

Future<void> _editGroup(BuildContext context, AppState app, DeviceGroup? g) async {
  final name = TextEditingController(text: g?.name ?? 'Группа');
  final selected = {...?g?.macs};
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(g == null ? 'Новая группа' : 'Группа'),
        content: SizedBox(
          width: 360,
          child: ListView(
            shrinkWrap: true,
            children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Название')),
              const SizedBox(height: 8),
              for (final d in app.devices.values)
                CheckboxListTile(
                  value: selected.contains(d.config.mac),
                  title: Text(d.config.name),
                  onChanged: (v) => set(() => v! ? selected.add(d.config.mac) : selected.remove(d.config.mac)),
                ),
            ],
          ),
        ),
        actions: [
          if (g != null)
            TextButton(
              onPressed: () {
                app.deleteGroup(g.id);
                Navigator.pop(c);
              },
              child: const Text('Удалить'),
            ),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
          FilledButton(
            onPressed: selected.isEmpty
                ? null
                : () {
                    app.saveGroup(DeviceGroup(
                      g?.id ?? DateTime.now().millisecondsSinceEpoch.toString(),
                      name.text.trim().isEmpty ? 'Группа' : name.text.trim(),
                      selected.toList(),
                    ));
                    Navigator.pop(c);
                  },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    ),
  );
}

class _DeviceCard extends StatelessWidget {
  final DeviceEntry d;
  const _DeviceCard(this.d);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final on = d.state?.on ?? false;
    final zones = d.previewZones.isNotEmpty
        ? d.previewZones
        : (d.state != null ? [d.state!.color.toColor()] : <Color>[]);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ControlPage(targetBuilder: (a) => a.targetFor(d.config.mac))),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.circle, size: 10, color: d.online ? Colors.greenAccent : Colors.redAccent),
                  const SizedBox(width: 8),
                  Expanded(child: Text(d.config.name, style: Theme.of(context).textTheme.titleMedium)),
                  Switch(
                    value: on,
                    onChanged: d.online ? (v) => app.setPower(app.targetFor(d.config.mac), v) : null,
                  ),
                ],
              ),
              Row(
                children: [
                  Icon(
                    d.activeKind == LinkKind.ble ? Icons.bluetooth : Icons.wifi,
                    size: 14,
                    color: Colors.white54,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      _linkText(d),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white54),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              StripPreview(zones: zones, on: on),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  final DeviceGroup g;
  const _GroupCard(this.g);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = app.targetForGroup(g);
    final anyOn = t.devices.any((d) => d.state?.on ?? false);
    return Card(
      child: ListTile(
        leading: const Icon(Icons.workspaces),
        title: Text(g.name),
        subtitle: Text(t.devices.map((d) => d.config.name).join(', ')),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(icon: const Icon(Icons.edit), onPressed: () => _editGroup(context, app, g)),
            Switch(value: anyOn, onChanged: (v) => app.setPower(t, v)),
          ],
        ),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ControlPage(targetBuilder: (a) => a.targetForGroup(g))),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final Future<int> Function() onSearch;
  const _Empty({required this.onSearch});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.light_mode_outlined, size: 64, color: Colors.white38),
              const SizedBox(height: 16),
              const Text('Контроллеров пока нет', style: TextStyle(fontSize: 18)),
              const SizedBox(height: 8),
              const Text(
                'Телефон или компьютер должен быть в той же Wi-Fi сети, что и контроллер.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(onPressed: onSearch, icon: const Icon(Icons.wifi_find), label: const Text('Найти в сети')),
            ],
          ),
        ),
      );
}

String _linkText(DeviceEntry d) {
  final where = switch (d.activeKind) {
    LinkKind.wifi => 'Wi-Fi ${d.config.ip}',
    LinkKind.ble => 'Bluetooth',
    null => [if (d.config.ip.isNotEmpty) d.config.ip, if (d.config.bleId != null) 'Bluetooth'].join(' / '),
  };
  if (!d.online) return '$where · не в сети';
  return '$where · ${d.state?.totalPoints ?? '?'} диодов';
}
