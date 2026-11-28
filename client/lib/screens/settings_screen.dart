import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../storage/local_database.dart';
import '../widgets/emoji_picker.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const _storage = FlutterSecureStorage();
  bool _notifications = true, _sounds = true, _readReceipts = true, _onlineStatus = true, _animations = true;
  bool _loading = true;
  String _quickReaction = '❤️';
  @override void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    final values = await Future.wait([_storage.read(key: 'settings_notifications'), _storage.read(key: 'settings_sounds'), _storage.read(key: 'settings_read_receipts'), _storage.read(key: 'settings_online_status'), _storage.read(key: 'settings_animations')]);
    final quick = await LocalDatabase.instance.getSetting('quick_reaction');
    if (!mounted) return;
    setState(() { _quickReaction = quick ?? '❤️'; _notifications = values[0] != 'false'; _sounds = values[1] != 'false'; _readReceipts = values[2] != 'false'; _onlineStatus = values[3] != 'false'; _animations = values[4] != 'false'; _loading = false; });
  }
  Future<void> _set(String key, bool value) => _storage.write(key: key, value: value.toString());
  Future<void> _chooseQuickReaction() async {
    const standard = ['❤️', '😂', '👍', '👎', '🔥', '🥰', '😮', '😢', '🤡', '💀'];
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF211820),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            ...standard.map((e) => InkWell(
              onTap: () => Navigator.pop(ctx, e),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(e, style: const TextStyle(fontSize: 28)),
              ),
            )),
            ActionChip(
              avatar: const Icon(Icons.emoji_emotions_outlined),
              label: const Text('Эмодзи связЬ'),
              onPressed: () => Navigator.pop(ctx, '__custom__'),
            ),
          ]),
        ),
      ),
    );
    if (picked == null) return;
    var value = picked;
    if (picked == '__custom__') {
      final code = await SvyazEmojiPicker.show(
        context,
        favorites: {},
        onFavoritesChanged: (_) {},
      );
      if (code == null) return;
      value = '~$code';
    }
    await LocalDatabase.instance.setting('quick_reaction', value);
    if (mounted) setState(() => _quickReaction = value);
  }

  Widget _switch(String title, String subtitle, bool value, String key, ValueChanged<bool> update) => SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)), subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)), value: value, onChanged: (v) { HapticFeedback.selectionClick(); setState(() => update(v)); _set(key, v); });
  @override Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(appBar: AppBar(title: const Text('Настройки')), body: ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 32), children: [
      const _SectionTitle('УВЕДОМЛЕНИЯ'),
      _switch('Уведомления', 'Настройка сохранена на этом устройстве; push-уведомления ещё не подключены', _notifications, 'settings_notifications', (v) => _notifications = v),
      _switch('Звуки', 'Сохраняется на устройстве; звуковые эффекты ещё не подключены', _sounds, 'settings_sounds', (v) => _sounds = v),
      const SizedBox(height: 20), const _SectionTitle('КОНФИДЕНЦИАЛЬНОСТЬ'),
      _switch('Отметки о прочтении', 'Локальный переключатель; серверные отметки о прочтении ещё не реализованы', _readReceipts, 'settings_read_receipts', (v) => _readReceipts = v),
      _switch('Статус «В сети»', 'Локальный переключатель; серверный статус присутствия ещё не реализован', _onlineStatus, 'settings_online_status', (v) => _onlineStatus = v),
      const SizedBox(height: 20), const _SectionTitle('СООБЩЕНИЯ'),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.touch_app_outlined),
        title: const Text('Быстрая реакция'),
        subtitle: const Text('Применяется двойным нажатием на сообщение'),
        trailing: _quickReaction.startsWith('~')
            ? Image.asset(svyazEmojiAsset(_quickReaction.substring(1)), width: 30, height: 30)
            : Text(_quickReaction, style: const TextStyle(fontSize: 24)),
        onTap: _chooseQuickReaction,
      ),
      const SizedBox(height: 20), const _SectionTitle('ВНЕШНИЙ ВИД'),
      _switch('Плавные анимации', 'Сохраняется на устройстве; анимации интерфейса пока не отключаются этим переключателем', _animations, 'settings_animations', (v) => _animations = v),
      const SizedBox(height: 20),
      Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: const Color(0xFF17171E), borderRadius: BorderRadius.circular(18), border: Border.all(color: const Color(0xFF2A2932))), child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('связЬ', style: TextStyle(fontFamily: 'serif', fontSize: 20, fontWeight: FontWeight.bold)), SizedBox(height: 4), Text('Версия 1.4.0 · Личные сообщения', style: TextStyle(color: Colors.white60, fontSize: 12))])),
    ]));
  }
}
class _SectionTitle extends StatelessWidget { const _SectionTitle(this.title); final String title; @override Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(title, style: const TextStyle(color: Color(0xFFB94A70), letterSpacing: 1.6, fontSize: 11, fontWeight: FontWeight.w800))); }
