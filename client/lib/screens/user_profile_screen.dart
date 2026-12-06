import 'dart:io';

import 'package:flutter/material.dart';
import '../core/palette.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../network/network_service.dart';
import '../storage/local_database.dart';

class UserProfileScreen extends StatefulWidget {
  const UserProfileScreen({
    super.key,
    required this.userId,
    this.onOpenChat,
  });

  final int userId;
  final Future<void> Function()? onOpenChat;

  @override
  State<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends State<UserProfileScreen> {
  Map<String, dynamic>? _user;
  String? _error;
  String? _localName;
  String? _localAvatarPath;
  bool _loading = true;
  bool _muted = false;
  bool _saving = false;

  String get _contactNameKey => 'contact_name_${widget.userId}';
  String get _contactAvatarKey => 'contact_avatar_${widget.userId}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        NetworkService.instance.userProfile(widget.userId),
        LocalDatabase.instance.getSetting(_contactNameKey),
        LocalDatabase.instance.getSetting(_contactAvatarKey),
        NetworkService.instance.isUserMuted(widget.userId),
      ]);
      if (!mounted) return;
      setState(() {
        _user = results[0] as Map<String, dynamic>;
        _localName = results[1] as String?;
        _localAvatarPath = results[2] as String?;
        _muted = results[3] as bool;
      });
    } catch (e) {
      if (mounted)
        setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _editLocalName() async {
    final controller = TextEditingController(text: _localName ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Имя контакта'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 48,
          decoration: const InputDecoration(labelText: 'Личное имя'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('Сохранить')),
        ],
      ),
    );
    controller.dispose();
    if (value == null) return;
    final clean = value.trim();
    if (clean.isEmpty) {
      await LocalDatabase.instance.setting(_contactNameKey, '');
    } else {
      await LocalDatabase.instance.setting(_contactNameKey, clean);
    }
    if (mounted) setState(() => _localName = clean.isEmpty ? null : clean);
  }

  Future<void> _changeLocalAvatar() async {
    try {
      final picked = await ImagePicker().pickImage(
          source: ImageSource.gallery, imageQuality: 88, maxWidth: 1024);
      if (picked == null) return;
      final directory = await getApplicationDocumentsDirectory();
      final extension = picked.path.contains('.')
          ? picked.path.split('.').last.toLowerCase()
          : 'jpg';
      final target = File(
          '${directory.path}/contact_${widget.userId}_${DateTime.now().millisecondsSinceEpoch}.$extension');
      await File(picked.path).copy(target.path);
      await LocalDatabase.instance.setting(_contactAvatarKey, target.path);
      if (mounted) setState(() => _localAvatarPath = target.path);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Не удалось изменить аватар контакта: $e')));
    }
  }

  Future<void> _toggleMute() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final value =
          await NetworkService.instance.setUserMuted(widget.userId, !_muted);
      if (mounted) setState(() => _muted = value);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openChatForCall() async {
    final openChat = widget.onOpenChat;
    if (openChat == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'Откройте личный чат, чтобы начать аудио- или видеозвонок.')),
      );
      return;
    }
    await openChat();
  }

  @override
  Widget build(BuildContext context) {
    final user = _user;
    final serverName = (user?['displayName'] ?? '').toString().trim();
    final publicName = serverName.isNotEmpty
        ? serverName
        : (user?['username'] ?? 'Пользователь').toString();
    final title = _localName?.isNotEmpty == true ? _localName! : publicName;
    final localFile = _localAvatarPath == null ? null : File(_localAvatarPath!);
    final hasLocalAvatar = localFile?.existsSync() == true;
    final remoteAvatar = (user?['avatarUrl'] ?? '').toString();
    final ImageProvider? avatarImage = hasLocalAvatar
        ? FileImage(localFile!)
        : remoteAvatar.isEmpty
            ? null
            : NetworkImage(
                NetworkService.instance.authenticatedMediaUrl(remoteAvatar),
                headers: {
                    'Authorization':
                        'Bearer ${NetworkService.instance.token ?? ''}'
                  });

    return Scaffold(
      appBar: AppBar(title: const Text('Профиль пользователя')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!, textAlign: TextAlign.center)))
              : ListView(
                  padding: const EdgeInsets.all(22),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: Pal.c(0xFF211820),
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(color: Pal.c(0xFF49303B)),
                      ),
                      child: Column(children: [
                        GestureDetector(
                          onTap: _changeLocalAvatar,
                          child: Stack(
                              alignment: Alignment.bottomRight,
                              children: [
                                CircleAvatar(
                                  radius: 48,
                                  backgroundColor: Pal.c(0xFF451326),
                                  backgroundImage: avatarImage,
                                  child: !hasLocalAvatar && remoteAvatar.isEmpty
                                      ? Text(
                                          title.isEmpty
                                              ? '?'
                                              : title[0].toUpperCase(),
                                          style: TextStyle(
                                              fontSize: 34,
                                              color: Pal.c(0xFFE7A0B8)))
                                      : null,
                                ),
                                CircleAvatar(
                                    radius: 15,
                                    backgroundColor: Pal.c(0xFF71334F),
                                    child: Icon(Icons.edit,
                                        size: 15, color: Colors.white)),
                              ]),
                        ),
                        const SizedBox(height: 14),
                        Text(title,
                            style: const TextStyle(
                                fontSize: 23, fontWeight: FontWeight.bold)),
                        Text('@${user?['username'] ?? ''}',
                            style: TextStyle(color: Pal.fg(0.6))),
                        if ((user?['about'] ?? '').toString().isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text(user!['about'].toString(),
                              textAlign: TextAlign.center,
                              style: const TextStyle(height: 1.4)),
                        ],
                        if (_localName != null || hasLocalAvatar)
                          Padding(
                              padding: EdgeInsets.only(top: 10),
                              child: Text(
                                  'Личные изменения видны только на этом устройстве',
                                  style: TextStyle(
                                      color: Pal.fg(0.54), fontSize: 11),
                                  textAlign: TextAlign.center)),
                      ]),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: widget.onOpenChat,
                      icon: const Icon(Icons.chat_bubble_outline),
                      label: const Text('Перейти в личные сообщения'),
                    ),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(
                          child: OutlinedButton.icon(
                              onPressed: _editLocalName,
                              icon: const Icon(Icons.drive_file_rename_outline),
                              label: const Text('Имя контакта'))),
                      const SizedBox(width: 8),
                      Expanded(
                          child: OutlinedButton.icon(
                              onPressed: _changeLocalAvatar,
                              icon: const Icon(Icons.image_outlined),
                              label: const Text('Аватар контакта'))),
                    ]),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _toggleMute,
                      icon: Icon(_muted
                          ? Icons.notifications_active_outlined
                          : Icons.notifications_off_outlined),
                      label: Text(_muted
                          ? 'Включить уведомления'
                          : 'Отключить уведомления'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _openChatForCall,
                      icon: const Icon(Icons.call_outlined),
                      label: const Text('Аудио- и видеозвонки доступны в чате'),
                    ),
                    const SizedBox(height: 14),
                    _info(Icons.alternate_email, 'Имя пользователя',
                        '@${user?['username'] ?? ''}'),
                    if ((user?['phone'] ?? '').toString().isNotEmpty)
                      _info(Icons.phone_iphone_rounded, 'Номер телефона',
                          user!['phone'].toString()),
                    _info(Icons.info_outline, 'О себе',
                        (user?['about'] ?? 'Не указано').toString()),
                    _info(Icons.calendar_today_outlined, 'В приложении с',
                        _date(user?['createdAt'])),
                    const SizedBox(height: 14),
                    const Text('Медиа и файлы',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text(
                        'Материалы из переписки будут доступны здесь после загрузки медиагалереи.',
                        style: TextStyle(color: Pal.fg(0.6), height: 1.4)),
                  ],
                ),
    );
  }

  Widget _info(IconData icon, String title, String value) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon, color: Pal.c(0xFFD04B78)),
        title: Text(title,
            style: TextStyle(color: Pal.fg(0.6), fontSize: 12)),
        subtitle: Text(value),
      );

  String _date(dynamic value) {
    final n = int.tryParse('$value');
    if (n == null || n <= 0) return '—';
    final d = DateTime.fromMillisecondsSinceEpoch(n);
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
  }
}
