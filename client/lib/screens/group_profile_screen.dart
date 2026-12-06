import 'dart:io';

import 'package:flutter/material.dart';
import '../core/palette.dart';
import 'package:image_picker/image_picker.dart';

import '../network/network_service.dart';

class GroupProfileScreen extends StatefulWidget {
  const GroupProfileScreen({
    super.key,
    required this.conversation,
    required this.onOpenUser,
  });

  final Map<String, dynamic> conversation;
  final Future<void> Function(int userId) onOpenUser;

  @override
  State<GroupProfileScreen> createState() => _GroupProfileScreenState();
}

class _GroupProfileScreenState extends State<GroupProfileScreen> {
  Map<String, dynamic>? _group;
  List<Map<String, dynamic>> _members = [];
  List<Map<String, dynamic>> _actions = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  String get _id => widget.conversation['id'].toString();
  bool get _isOwner => _group?['myRole'] == 'owner';
  bool get _isAdmin => _isOwner || _group?['myRole'] == 'admin';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final profile = await NetworkService.instance.groupProfile(_id);
      final actions = await NetworkService.instance.groupActions(_id);
      if (!mounted) return;
      setState(() {
        _group = Map<String, dynamic>.from(profile['group'] as Map);
        widget.conversation['title'] = _group!['title'];
        widget.conversation['avatarUrl'] = _group!['avatarUrl'];
        widget.conversation['memberCount'] = _group!['memberCount'];
        _members = (profile['members'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _actions = actions;
        _error = null;
      });
    } catch (e) {
      if (mounted)
        setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _editInfo() async {
    final title = TextEditingController(text: '${_group?['title'] ?? ''}');
    final description =
        TextEditingController(text: '${_group?['description'] ?? ''}');
    final values = await showDialog<List<String>>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Информация о группе'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: title,
              maxLength: 48,
              decoration: const InputDecoration(labelText: 'Название')),
          TextField(
              controller: description,
              maxLength: 500,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Описание')),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(
                  context, [title.text.trim(), description.text.trim()]),
              child: const Text('Сохранить')),
        ],
      ),
    );
    title.dispose();
    description.dispose();
    if (values == null) return;
    if (values[0].length < 2) {
      _toast('Название должно содержать минимум 2 символа.');
      return;
    }
    await _run(() async {
      await NetworkService.instance
          .updateGroupProfile(_id, title: values[0], description: values[1]);
      await _load();
    });
  }

  Future<void> _changeAvatar() async {
    try {
      final picked = await ImagePicker().pickImage(
          source: ImageSource.gallery, imageQuality: 88, maxWidth: 1024);
      if (picked == null) return;
      await _run(() async {
        await NetworkService.instance.uploadGroupAvatar(_id, File(picked.path));
        await _load();
      });
    } catch (e) {
      _toast('$e');
    }
  }

  Future<void> _editSettings() async {
    var invite = _group?['membersCanInvite'] == true;
    var edit = _group?['membersCanEditInfo'] == true;
    var calls = _group?['membersCanStartCalls'] == true;

    final values = await showDialog<List<bool>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Разрешения участников'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                value: invite,
                onChanged: (v) => setDialogState(() => invite = v),
                title: const Text('Приглашать участников'),
              ),
              SwitchListTile(
                value: edit,
                onChanged: (v) => setDialogState(() => edit = v),
                title: const Text('Изменять название и описание'),
              ),
              SwitchListTile(
                value: calls,
                onChanged: (v) => setDialogState(() => calls = v),
                title: const Text('Начинать звонки'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, [invite, edit, calls]),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );

    if (values == null) return;

    await _run(() async {
      await NetworkService.instance.updateGroupSettings(
        _id,
        membersCanInvite: values[0],
        membersCanEditInfo: values[1],
        membersCanStartCalls: values[2],
      );
      await _load();
    });
  }

  Future<void> _leave() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Покинуть группу?'),
        content:
            const Text('Вы больше не будете получать сообщения этой группы.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Покинуть')),
        ],
      ),
    );
    if (confirm != true) return;
    await _run(() async {
      await NetworkService.instance.leaveGroup(_id);
      if (!mounted) return;
      final navigator = Navigator.of(context);
      navigator.pop();
      navigator.pop();
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      _toast('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String value) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(value.replaceFirst('Exception: ', ''))));
  }

  String _actionLabel(Map<String, dynamic> action) {
    switch (action['action']) {
      case 'group_created':
        return '${action['actorName']} создал группу';
      case 'member_added':
        return '${action['actorName']} добавил участника';
      case 'member_left':
        return '${action['actorName']} покинул группу';
      case 'ownership_transferred':
        return '${action['actorName']} передал владение группой';
      case 'profile_updated':
        return '${action['actorName']} изменил информацию группы';
      case 'settings_updated':
        return '${action['actorName']} изменил разрешения';
      case 'avatar_updated':
        return '${action['actorName']} изменил аватар группы';
      default:
        return '${action['actorName']} · действие группы';
    }
  }

  @override
  Widget build(BuildContext context) {
    final group = _group;
    final avatar = (group?['avatarUrl'] ?? '').toString();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Профиль группы'),
        actions: [
          if (_isAdmin)
            IconButton(
                onPressed: _busy ? null : _editInfo,
                tooltip: 'Изменить группу',
                icon: const Icon(Icons.edit_outlined)),
          if (_isOwner)
            IconButton(
                onPressed: _busy ? null : _editSettings,
                tooltip: 'Настройки группы',
                icon: const Icon(Icons.settings_outlined)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!, textAlign: TextAlign.center)))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(18),
                    children: [
                      Center(
                        child: Column(children: [
                          GestureDetector(
                            onTap: _isOwner ? _changeAvatar : null,
                            child: Stack(
                                alignment: Alignment.bottomRight,
                                children: [
                                  CircleAvatar(
                                    radius: 48,
                                    backgroundColor: Pal.c(0xFF451326),
                                    backgroundImage: avatar.isEmpty
                                        ? null
                                        : NetworkImage(
                                            NetworkService.instance
                                                .authenticatedMediaUrl(avatar),
                                            headers: {
                                                'Authorization':
                                                    'Bearer ${NetworkService.instance.token ?? ''}'
                                              }),
                                    child: avatar.isEmpty
                                        ? Icon(Icons.groups_rounded,
                                            size: 44, color: Pal.c(0xFFE7A0B8))
                                        : null,
                                  ),
                                  if (_isOwner)
                                    CircleAvatar(
                                        radius: 14,
                                        backgroundColor: Pal.c(0xFF71334F),
                                        child: Icon(Icons.edit,
                                            size: 14, color: Colors.white)),
                                ]),
                          ),
                          const SizedBox(height: 12),
                          Text('${group?['title'] ?? 'Группа'}',
                              style: const TextStyle(
                                  fontSize: 23, fontWeight: FontWeight.bold),
                              textAlign: TextAlign.center),
                          Text(
                              '${_members.length} участников · ${group?['myRole'] ?? 'member'}',
                              style: TextStyle(color: Pal.fg(0.6))),
                          if ('${group?['description'] ?? ''}'.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text('${group?['description']}',
                                textAlign: TextAlign.center,
                                style: const TextStyle(height: 1.4)),
                          ],
                        ]),
                      ),
                      const SizedBox(height: 22),
                      Row(children: [
                        const Expanded(
                            child: Text('Участники',
                                style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700))),
                        Text('${_members.length}',
                            style: TextStyle(color: Pal.fg(0.6))),
                      ]),
                      const SizedBox(height: 8),
                      for (final member in _members)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(
                            backgroundColor: Pal.c(0xFF451326),
                            child: Text(_initial(member),
                                style:
                                    TextStyle(color: Pal.c(0xFFE7A0B8))),
                          ),
                          title: Text(
                              (member['displayName'] ?? '').toString().isEmpty
                                  ? '@${member['username']}'
                                  : '${member['displayName']}'),
                          subtitle: Text(
                              '@${member['username']} · ${member['role']}'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => widget
                              .onOpenUser(int.tryParse('${member['id']}') ?? 0),
                        ),
                      const Divider(height: 28),
                      const Text('Последние действия',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      if (_actions.isEmpty)
                        Text('История пока пуста',
                            style: TextStyle(color: Pal.fg(0.54))),
                      for (final action in _actions.take(12))
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          leading: Icon(Icons.history,
                              color: Pal.c(0xFFD04B78)),
                          title: Text(_actionLabel(action)),
                          subtitle: Text(_date(action['createdAt'])),
                        ),
                      const SizedBox(height: 18),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _leave,
                        icon: const Icon(Icons.logout),
                        label: const Text('Покинуть группу'),
                      ),
                      if (_isOwner)
                        Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                                'Если вы владелец, права автоматически перейдут следующему участнику. Если вы единственный участник, группа будет удалена.',
                                style: TextStyle(color: Pal.fg(0.54)),
                                textAlign: TextAlign.center)),
                      if (_busy)
                        const Padding(
                            padding: EdgeInsets.only(top: 14),
                            child: Center(child: CircularProgressIndicator())),
                    ],
                  ),
                ),
    );
  }

  String _initial(Map<String, dynamic> member) {
    final value =
        (member['displayName'] ?? member['username'] ?? '?').toString().trim();
    return value.isEmpty ? '?' : value[0].toUpperCase();
  }

  String _date(dynamic value) {
    final n = int.tryParse('$value');
    if (n == null || n <= 0) return '—';
    final d = DateTime.fromMillisecondsSinceEpoch(n);
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }
}
