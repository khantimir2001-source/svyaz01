import 'dart:async';
import 'package:flutter/material.dart';
import '../core/palette.dart';
import 'package:flutter/services.dart';
import 'dart:io';

import '../network/network_service.dart';
import '../storage/local_database.dart';
import '../widgets/neu/neu_avatar.dart';
import '../widgets/neu/neu_bottom_bar.dart';
import '../widgets/neu/neu_container.dart';
import 'chat_screen.dart';
import 'contacts_screen.dart';
import 'new_group_screen.dart';
import 'profile_screen.dart';
import 'terminal_screen.dart';
import 'maps_screen.dart';
import 'calendar_screen.dart';
import 'call_screen.dart';
import '../services/push_notification_service.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onLogout, required this.username});
  final Future<void> Function() onLogout;
  final String username;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  List<Map<String, dynamic>> _conversations = [];
  bool _loading = true;
  String? _error;
  String _query = '';
  final Set<String> _handledIncomingCalls = {};
  final List<String> _handledIncomingCallOrder = [];
  StreamSubscription<Map<String, dynamic>>? _pushCallSubscription;

  @override
  void initState() {
    super.initState();
    _load();
    _connectCallEvents();
    final push = PushNotificationService.instance;
    _pushCallSubscription = push.callEvents.listen(_handleCallEvent);
    final pending = push.takePendingCallEvent();
    if (pending != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleCallEvent(pending);
      });
    }
  }

  @override
  void dispose() {
    _pushCallSubscription?.cancel();
    NetworkService.instance.disconnectRealtime();
    super.dispose();
  }

  Future<void> _connectCallEvents() async {
    await NetworkService.instance
        .connectRealtime((_) {}, onCallEvent: _handleCallEvent);
  }

  Future<void> _handleCallEvent(Map<String, dynamic> event) async {
    if (!mounted || event['type'] != 'call_incoming') return;
    final call = event['call'];
    if (call is! Map) return;
    final id = '${call['id'] ?? ''}';
    if (id.isEmpty || !_handledIncomingCalls.add(id)) return;
    _handledIncomingCallOrder.add(id);
    if (_handledIncomingCallOrder.length > 100) {
      final expiredId = _handledIncomingCallOrder.removeAt(0);
      _handledIncomingCalls.remove(expiredId);
    }
    final accept = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              backgroundColor: Pal.c(0xFF211820),
              title: Text(
                  'Входящий ${call['callType'] == 'video' ? 'видеозвонок' : 'звонок'}'),
              content: Text('${call['callerName'] ?? 'Собеседник'} звонит вам'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Отклонить')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Ответить')),
              ],
            ));
    if (!mounted) return;
    try {
      if (accept == true) {
        await NetworkService.instance.answerCall(id);
        if (!mounted) return;
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => CallScreen(
                  callId: id,
                  callType: '${call['callType'] ?? 'audio'}',
                  peerName: '${call['callerName'] ?? 'Собеседник'}',
                  isCaller: false,
                )));
      } else {
        await NetworkService.instance.declineCall(id);
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ошибка звонка: $e')));
    }
  }

  Future<void> _load() async {
    try {
      final data = await NetworkService.instance.conversations();
      for (final conversation in data) {
        if (conversation['isGroup'] == true) continue;
        final peerId = int.tryParse('${conversation['peerId'] ?? ''}');
        if (peerId == null || peerId <= 0) continue;
        final localName =
            await LocalDatabase.instance.getSetting('contact_name_$peerId');
        final localAvatar =
            await LocalDatabase.instance.getSetting('contact_avatar_$peerId');
        if (localName != null && localName.isNotEmpty)
          conversation['localContactName'] = localName;
        if (localAvatar != null && File(localAvatar).existsSync())
          conversation['localContactAvatar'] = localAvatar;
      }
      if (!mounted) return;
      setState(() {
        _conversations = data;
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

  Future<void> _newGroup() async {
    final conversation = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(builder: (_) => const NewGroupScreen()),
    );
    if (conversation == null || !mounted) return;
    await _load();
    await _openChat(conversation);
  }

  Future<void> _newChat() async {
    final user = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(builder: (_) => const ContactsScreen()),
    );
    if (user == null || !mounted) return;
    try {
      final conversation = await NetworkService.instance
          .openDirectConversation(int.parse('${user['id']}'));
      await _load();
      if (mounted) await _openChat(conversation);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _openChat(Map<String, dynamic> conversation) async {
    try {
      final user = await NetworkService.instance.currentUser();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChatScreen(
          conversation: conversation,
          currentUserId: int.parse('${user['id']}'),
        ),
      ));
      await _connectCallEvents();
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  String _preview(dynamic value) {
    final text = value?.toString() ?? '';
    if (text.contains('"format":"svyaz-e2ee-v1"') ||
        text.contains('"format":"svyaz-media-e2ee-v1"')) {
      return '🔒 Зашифрованное сообщение';
    }
    return text;
  }

  List<Map<String, dynamic>> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _conversations;
    return _conversations.where((c) {
      final title = _chatTitle(c).toLowerCase();
      final username = (c['peerUsername'] ?? '').toString().toLowerCase();
      return title.contains(q) || username.contains(q);
    }).toList();
  }

  String _chatTitle(Map<String, dynamic> c) {
    final local = c['localContactName']?.toString().trim() ?? '';
    if (local.isNotEmpty) return local;
    final display = c['peerDisplayName']?.toString().trim() ?? '';
    if (display.isNotEmpty) return display;
    final title = c['title']?.toString().trim() ?? '';
    if (title.isNotEmpty) return title;
    return c['peerUsername']?.toString() ?? 'Личный чат';
  }

  String _timeLabel(dynamic raw) {
    final value = raw is num ? raw.toInt() : int.tryParse('$raw');
    if (value == null || value <= 0) return '';
    final date = DateTime.fromMillisecondsSinceEpoch(value).toLocal();
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    if (date.year == now.year &&
        date.month == now.month &&
        date.day == now.day) {
      return '${two(date.hour)}:${two(date.minute)}';
    }
    if (now.difference(DateTime(date.year, date.month, date.day)).inDays == 1) {
      return 'вчера';
    }
    return '${two(date.day)}.${two(date.month)}';
  }

  bool _conversationIsGroup(Map<String, dynamic> c) {
    final raw = c['isGroup'] ?? c['is_group'] ?? c['type'];
    return raw == true || raw == 1 || raw == '1' || raw == 'group';
  }

  ImageProvider? _avatarFor(Map<String, dynamic> c) {
    final local = c['localContactAvatar']?.toString().trim() ?? '';
    if (local.isNotEmpty) {
      final file = File(local);
      if (file.existsSync()) return FileImage(file);
    }

    final isGroup = _conversationIsGroup(c);
    final candidates = isGroup
        ? [c['avatarUrl'], c['avatar_url'], c['groupAvatarUrl']]
        : [c['peerAvatarUrl'], c['peer_avatar_url'], c['avatarUrl']];
    final url = candidates
        .map((value) => value?.toString().trim() ?? '')
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    if (url.isEmpty) return null;

    final resolved = NetworkService.instance.authenticatedMediaUrl(url);
    if (resolved.isEmpty) return null;
    return NetworkImage(
      resolved,
      headers: {
        'Authorization': 'Bearer ${NetworkService.instance.token ?? ''}',
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _chats(),
      _calls(),
      _modules(),
      ProfileScreen(username: widget.username, onLogout: widget.onLogout),
    ];
    return Scaffold(
      backgroundColor: Pal.c(0xFF1B1B22),
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 240),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: KeyedSubtree(key: ValueKey(_tab), child: pages[_tab]),
        ),
      ),
      bottomNavigationBar: NeuBottomBar(
        items: NeuBottomBar.defaultItems,
        currentIndex: _tab,
        onChanged: (i) {
          if (i != _tab) HapticFeedback.selectionClick();
          setState(() => _tab = i);
        },
      ),
    );
  }

  Widget _chats() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(21, 17, 18, 8),
            child: Row(
              children: [
                NeuAvatar(size: 48, label: widget.username),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ЛИЧНЫЕ СООБЩЕНИЯ',
                        style: TextStyle(
                          color: Pal.c(0xFFC36A88),
                          letterSpacing: 1.7,
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Чаты',
                        style: TextStyle(
                          fontFamily: 'serif',
                          fontSize: 31,
                          height: 1.05,
                          fontWeight: FontWeight.bold,
                          color: Pal.foreground,
                        ),
                      ),
                    ],
                  ),
                ),
                _headerAction(
                  icon: Icons.group_add_outlined,
                  tooltip: 'Создать группу',
                  onTap: _newGroup,
                ),
                const SizedBox(width: 8),
                _headerAction(
                  icon: Icons.terminal_rounded,
                  tooltip: 'Терминал',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const TerminalScreen()),
                  ),
                ),
                const SizedBox(width: 8),
                NeuContainer(
                  circle: true,
                  width: 43,
                  height: 43,
                  depth: 3,
                  color: Pal.c(0xFF8F1743),
                  onTap: _newChat,
                  child: const Icon(Icons.add, color: Colors.white, size: 25),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 15),
            child: NeuContainer(
              inset: true,
              radius: 24,
              height: 49,
              color: Pal.c(0xFF17171D),
              padding: const EdgeInsets.symmetric(horizontal: 17),
              child: Row(
                children: [
                  Icon(Icons.search_rounded,
                      color: Pal.c(0xFF9C98A2), size: 21),
                  const SizedBox(width: 11),
                  Expanded(
                    child: TextField(
                      onChanged: (value) => setState(() => _query = value),
                      style: const TextStyle(fontSize: 14),
                      decoration: InputDecoration(
                        hintText: 'Поиск в чатах',
                        hintStyle: TextStyle(color: Pal.c(0xFF77747E)),
                        border: InputBorder.none,
                        isCollapsed: true,
                      ),
                    ),
                  ),
                  if (_query.isNotEmpty)
                    GestureDetector(
                      onTap: () => setState(() => _query = ''),
                      child: Icon(Icons.close_rounded,
                          size: 18, color: Pal.c(0xFF9C98A2)),
                    ),
                ],
              ),
            ),
          ),
          Expanded(child: _buildList()),
        ],
      );

  Widget _headerAction({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) =>
      Tooltip(
        message: tooltip,
        child: NeuContainer(
          circle: true,
          width: 39,
          height: 39,
          depth: 3,
          onTap: onTap,
          child: Icon(icon, size: 19, color: Pal.c(0xFFD58AA3)),
        ),
      );

  Widget _buildList() {
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(color: Pal.c(0xFFB50945)),
      );
    }
    if (_error != null && _conversations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              FilledButton(onPressed: _load, child: const Text('Повторить')),
            ],
          ),
        ),
      );
    }
    final rows = _filtered;
    if (rows.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        color: Pal.c(0xFFB50945),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            const SizedBox(height: 78),
            Center(
              child: Column(
                children: [
                  NeuContainer(
                    width: 92,
                    height: 92,
                    radius: 28,
                    depth: 5,
                    color: Pal.c(0xFF291923),
                    child: Icon(Icons.forum_outlined,
                        size: 40, color: Pal.c(0xFFD36A8D)),
                  ),
                  const SizedBox(height: 23),
                  Text(
                    _query.isEmpty ? 'Пока тихо' : 'Ничего не найдено',
                    style: const TextStyle(
                      fontFamily: 'serif',
                      fontSize: 27,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 36),
                    child: Text(
                      _query.isEmpty
                          ? 'Найдите пользователя и начните первый личный разговор.'
                          : 'Попробуйте изменить поисковый запрос.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: Pal.fg(0.6), height: 1.5, fontSize: 13),
                    ),
                  ),
                  if (_query.isEmpty) ...[
                    const SizedBox(height: 22),
                    FilledButton.icon(
                      onPressed: _newChat,
                      icon: const Icon(Icons.add),
                      label: const Text('Новый чат'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      color: Pal.c(0xFFB50945),
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(17, 1, 17, 18),
        itemCount: rows.length,
        separatorBuilder: (_, __) => const SizedBox(height: 9),
        itemBuilder: (context, i) {
          final c = rows[i];
          final isGroup = _conversationIsGroup(c);
          final title = _chatTitle(c);
          final rawLast = c['lastMessage']?.toString() ?? '';
          final last = rawLast.isEmpty
              ? (isGroup
                  ? 'Группа · ${c['memberCount'] ?? 0} участников'
                  : 'Нет сообщений')
              : _preview(rawLast);
          final unread = int.tryParse('${c['unreadCount'] ?? 0}') ?? 0;
          final time = _timeLabel(c['updatedAt']);

          return TweenAnimationBuilder<double>(
            key: ValueKey(c['id'] ?? 'chat_$i'),
            tween: Tween(begin: 0, end: 1),
            duration:
                Duration(milliseconds: 190 + (i.clamp(0, 5) * 28).toInt()),
            curve: Curves.easeOutCubic,
            builder: (context, value, child) => Opacity(
              opacity: value,
              child: Transform.translate(
                offset: Offset(0, 9 * (1 - value)),
                child: child,
              ),
            ),
            child: NeuContainer(
              radius: 19,
              depth: 4,
              color: Pal.c(0xFF202027),
              onTap: () {
                HapticFeedback.selectionClick();
                _openChat(c);
              },
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
              child: Row(
                children: [
                  NeuAvatar(
                    size: 55,
                    image: _avatarFor(c),
                    label: title,
                    isGroup: isGroup,
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: Pal.foreground,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          last,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Pal.c(0xFFAAA6B0),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (time.isNotEmpty)
                        Text(
                          time,
                          style: TextStyle(
                            color: unread > 0
                                ? Pal.c(0xFFD58AA3)
                                : Pal.c(0xFF85818B),
                            fontSize: 10,
                          ),
                        ),
                      const SizedBox(height: 7),
                      if (unread > 0)
                        NeuContainer(
                          radius: 10,
                          depth: 2,
                          color: Pal.c(0xFF8F1743),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          child: Text(
                            unread > 99 ? '99+' : '$unread',
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        )
                      else
                        Icon(Icons.chevron_right_rounded,
                            color: Pal.c(0xFF77737E), size: 20),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _calls() => FutureBuilder<List<Map<String, dynamic>>>(
        future: NetworkService.instance.callHistory(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _sectionPage(
                'СВЯZЬ В РЕАЛЬНОМ ВРЕМЕНИ',
                'Звонки',
                Icons.call_outlined,
                'Не удалось загрузить историю: ${snapshot.error}');
          }
          final calls = snapshot.data ?? [];
          if (calls.isEmpty) {
            return _sectionPage(
                'СВЯZЬ В РЕАЛЬНОМ ВРЕМЕНИ',
                'Звонки',
                Icons.call_outlined,
                'История звонков пока пуста. Начать звонок можно из личного чата.');
          }
          return ListView(padding: const EdgeInsets.all(18), children: [
            Text('ИСТОРИЯ СВЯЗИ',
                style: TextStyle(
                    color: Pal.c(0xFFB94A70),
                    letterSpacing: 1.8,
                    fontSize: 10,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('Звонки',
                style: TextStyle(
                    fontFamily: 'serif',
                    fontSize: 32,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            for (final call in calls)
              Card(
                  color: Pal.c(0xFF202027),
                  child: ListTile(
                    leading: Icon(
                        call['call_type'] == 'video' ||
                                call['callType'] == 'video'
                            ? Icons.videocam_outlined
                            : Icons.call_outlined,
                        color: Pal.c(0xFFD36A8D)),
                    title: Text(call['callType'] == 'video' ||
                            call['call_type'] == 'video'
                        ? 'Видеозвонок'
                        : 'Голосовой звонок'),
                    subtitle: Text(
                        '${_callStatus(call['status'])} · ${_callDate(call['createdAt'] ?? call['created_at'])}'),
                  )),
          ]);
        },
      );

  String _callStatus(dynamic value) => switch ('$value') {
        'ringing' => 'Вызов',
        'active' => 'Состоялся',
        'rejected' => 'Отклонён',
        'ended' => 'Завершён',
        'missed' => 'Пропущен',
        _ => 'Неизвестно'
      };

  String _callDate(dynamic raw) {
    final ms = raw is num ? raw.toInt() : int.tryParse('$raw') ?? 0;
    if (ms <= 0) return 'Дата неизвестна';
    final d = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  Widget _modules() => ListView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 30),
        children: [
          Text('РАСШИРЕНИЯ СВЯZЬ',
              style: TextStyle(
                  color: Pal.c(0xFFB94A70),
                  letterSpacing: 2,
                  fontSize: 11,
                  fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text('Модули',
              style: TextStyle(
                  fontFamily: 'serif',
                  fontSize: 36,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 18),
          _moduleAction(
              Icons.map_outlined,
              'Карты',
              'Местоположение и сохранённые места',
              () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const MapsScreen()))),
          _moduleAction(
              Icons.calendar_month_outlined,
              'Календарь',
              'События и планы на каждый день',
              () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const CalendarScreen()))),
          _moduleAction(
              Icons.admin_panel_settings_outlined,
              'Безопасность',
              'Устройства и настройки аккаунта',
              () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => ProfileScreen(
                          username: widget.username,
                          onLogout: widget.onLogout)))),
        ],
      );

  Widget _moduleAction(
          IconData icon, String title, String subtitle, VoidCallback onTap) =>
      Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
            color: Pal.c(0xFF202027),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: Pal.c(0xFF302A33))),
        child: ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            leading: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                    color: Pal.c(0xFF351322),
                    borderRadius: BorderRadius.circular(15)),
                child: Icon(icon, color: Pal.c(0xFFD04B78))),
            title: Text(title,
                style: const TextStyle(
                    fontFamily: 'serif',
                    fontSize: 19,
                    fontWeight: FontWeight.bold)),
            subtitle: Text(subtitle,
                style: TextStyle(color: Pal.fg(0.6), fontSize: 12)),
            trailing: Icon(Icons.chevron_right, color: Pal.fg(0.54)),
            onTap: onTap),
      );

  Widget _module(IconData icon, String title, String subtitle) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Pal.c(0xFF202027),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Pal.c(0xFF302A33)),
          boxShadow: const [
            BoxShadow(
                color: Color(0x66000000), offset: Offset(4, 4), blurRadius: 9),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                  color: Pal.c(0xFF351322),
                  borderRadius: BorderRadius.circular(15)),
              child: Icon(icon, color: Pal.c(0xFFD04B78)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          fontFamily: 'serif',
                          fontSize: 19,
                          fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text(subtitle,
                      style:
                          TextStyle(color: Pal.fg(0.6), fontSize: 12)),
                ],
              ),
            ),
            Text('СКОРО',
                style: TextStyle(
                    color: Pal.fg(0.38),
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1)),
          ],
        ),
      );

  Widget _sectionPage(
          String eyebrow, String title, IconData icon, String text) =>
      Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              NeuContainer(
                width: 90,
                height: 90,
                radius: 28,
                color: Pal.c(0xFF291923),
                child: Icon(icon, size: 42, color: Pal.c(0xFFD36A8D)),
              ),
              const SizedBox(height: 22),
              Text(eyebrow,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: Pal.c(0xFFB94A70),
                      fontSize: 10,
                      letterSpacing: 1.5,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text(title,
                  style: const TextStyle(
                      fontFamily: 'serif',
                      fontSize: 32,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              Text(text,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Pal.fg(0.6), height: 1.5)),
            ],
          ),
        ),
      );
}
