import 'package:flutter/material.dart';
import '../core/palette.dart';
import 'package:flutter/services.dart';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import '../network/network_service.dart';
import 'settings_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen(
      {super.key, required this.username, required this.onLogout});
  final String username;
  final Future<void> Function() onLogout;
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _name = TextEditingController();
  final _about = TextEditingController();
  final _phone = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  String _username = '';
  String? _avatarUrl;
  bool _avatarBusy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final user = await NetworkService.instance.currentUser();
      if (!mounted) return;
      _username = user['username']?.toString() ?? widget.username;
      _name.text = user['displayName']?.toString() ?? '';
      _about.text = user['about']?.toString() ?? '';
      _phone.text = user['phone']?.toString() ?? '';
      _avatarUrl = user['avatarUrl']?.toString();
      setState(() {
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _loading = false;
          _error = '$e';
        });
    }
  }

  Future<void> _pickAvatar() async {
    if (_avatarBusy) return;
    final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery, imageQuality: 88, maxWidth: 1200);
    if (picked == null || !mounted) return;
    setState(() {
      _avatarBusy = true;
      _error = null;
    });
    try {
      final url = await NetworkService.instance.uploadAvatar(File(picked.path));
      if (mounted) setState(() => _avatarUrl = url);
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Аватар обновлён')));
    } catch (e) {
      if (mounted)
        setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _avatarBusy = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    HapticFeedback.lightImpact();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await NetworkService.instance.updateProfile(
          displayName: _name.text.trim(),
          about: _about.text.trim(),
          phone: _phone.text.trim());
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Профиль сохранён')));
    } catch (e) {
      if (mounted)
        setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (_loading) return const Center(child: CircularProgressIndicator());
    return ListView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 36),
        children: [
          Text('ВАШЕ ПРОСТРАНСТВО',
              style: TextStyle(
                  color: Pal.c(0xFFB94A70),
                  letterSpacing: 2,
                  fontSize: 11,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          const Text('Профиль',
              style: TextStyle(
                  fontFamily: 'serif',
                  fontSize: 34,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 24),
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Pal.c(0xFF211820), Pal.c(0xFF17171E)],
              ),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(color: Pal.c(0xFF49303B)),
            ),
            child: Column(children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                child: GestureDetector(
                  onTap: _pickAvatar,
                  child: Stack(alignment: Alignment.bottomRight, children: [
                    CircleAvatar(
                      key: ValueKey(_avatarUrl ?? _username),
                      radius: 42,
                      backgroundColor: Pal.c(0xFF451326),
                      backgroundImage: _avatarUrl == null
                          ? null
                          : NetworkImage(
                              NetworkService.instance
                                  .authenticatedMediaUrl(_avatarUrl!),
                              headers: {
                                  'Authorization':
                                      'Bearer ${NetworkService.instance.token ?? ''}'
                                }),
                      child: _avatarUrl == null
                          ? Text(
                              (_name.text.trim().isNotEmpty
                                          ? _name.text.trim()
                                          : _username)
                                      .isEmpty
                                  ? '?'
                                  : (_name.text.trim().isNotEmpty
                                          ? _name.text.trim()
                                          : _username)
                                      .substring(0, 1)
                                      .toUpperCase(),
                              style: TextStyle(
                                  fontSize: 30, color: Pal.c(0xFFE7A0B8)),
                            )
                          : null,
                    ),
                    Container(
                        width: 27,
                        height: 27,
                        decoration: BoxDecoration(
                            color: Pal.c(0xFF9B1D4B),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                                color: Pal.c(0xFF211820), width: 2)),
                        child: Icon(
                            _avatarBusy
                                ? Icons.hourglass_top
                                : Icons.camera_alt,
                            size: 14,
                            color: Colors.white)),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: Text(
                  _name.text.trim().isEmpty ? _username : _name.text.trim(),
                  key: ValueKey(_name.text.trim().isEmpty
                      ? _username
                      : _name.text.trim()),
                  style: const TextStyle(
                      fontSize: 21, fontWeight: FontWeight.w700),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 4),
              Text('@$_username',
                  style: TextStyle(color: colors.onSurfaceVariant)),
              if (_phone.text.trim().isNotEmpty) ...[
                const SizedBox(height: 7),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.phone_iphone_rounded,
                      size: 14, color: Pal.c(0xFFD16A91)),
                  const SizedBox(width: 6),
                  Text(_phone.text.trim(),
                      style: TextStyle(
                          color: colors.onSurfaceVariant, fontSize: 13)),
                ]),
              ],
              if (_about.text.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  child: Text(
                    _about.text.trim(),
                    key: ValueKey(_about.text.trim()),
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(color: colors.onSurfaceVariant, height: 1.35),
                  ),
                ),
              ],
            ]),
          ),
          const SizedBox(height: 24),
          const Text('ИМЯ',
              style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          TextField(
              controller: _name,
              maxLength: 48,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                  hintText: 'Как к вам обращаться', counterText: '')),
          const SizedBox(height: 16),
          const Text('НОМЕР ТЕЛЕФОНА',
              style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: '+79991234567',
              prefixIcon: Icon(Icons.phone_iphone_rounded),
              helperText: 'Формат: +код страны и номер',
            ),
          ),
          const SizedBox(height: 16),
          const Text('О СЕБЕ',
              style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          TextField(
              controller: _about,
              maxLength: 160,
              maxLines: 3,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                  hintText: 'Коротко расскажите о себе', counterText: '')),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: colors.error))
          ],
          const SizedBox(height: 18),
          SizedBox(
              height: 54,
              child: FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Сохранить изменения'))),
          const SizedBox(height: 24),
          _ProfileAction(
              icon: Icons.tune_rounded,
              title: 'Настройки',
              subtitle: 'Уведомления и конфиденциальность',
              onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsScreen()))),
          _ProfileAction(
              icon: Icons.verified_user_outlined,
              title: 'Проверка устройств',
              subtitle: 'Криптографические ключи и устройства',
              onTap: () => ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                      content: Text(
                          'Управление устройствами доступно в отдельном разделе безопасности.')))),
          _ProfileAction(
              icon: Icons.logout_rounded,
              title: 'Выйти из аккаунта',
              subtitle: 'Завершить текущую сессию',
              color: colors.error,
              onTap: widget.onLogout),
        ]);
  }
}

class _ProfileAction extends StatelessWidget {
  const _ProfileAction(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.onTap,
      this.color});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Color? color;
  @override
  Widget build(BuildContext context) => ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
              color: Pal.c(0xFF351322),
              borderRadius: BorderRadius.circular(14)),
          child: Icon(icon, color: color ?? Pal.c(0xFFD04B78))),
      title: Text(title,
          style: TextStyle(fontWeight: FontWeight.w600, color: color)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap);
}
