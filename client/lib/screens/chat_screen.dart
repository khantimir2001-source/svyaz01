import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:camera/camera.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import '../core/palette.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';
import '../core/config.dart';
import '../models/message.dart';
import '../network/network_service.dart';
import 'calendar_screen.dart';
import '../storage/local_database.dart';
import '../security/chat_encryption.dart';
import '../security/media_encryption.dart';
import 'device_verification_screen.dart';
import 'media_gallery_screen.dart';
import 'user_profile_screen.dart';
import 'group_profile_screen.dart';
import '../widgets/emoji_picker.dart';
import 'call_screen.dart';
import 'maps_screen.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen(
      {super.key, required this.conversation, required this.currentUserId});
  final Map<String, dynamic> conversation;
  final int currentUserId;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = _EmojiTextController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();
  final Map<String, GlobalKey> _messageKeys = {};
  String? _highlightedMessageId;
  String? _replyDragMessageId;
  double _replyDragOffset = 0;
  Offset? _messageTapPosition;
  final _db = LocalDatabase.instance;
  final _network = NetworkService.instance;
  final _encryption = ChatEncryption();
  final _mediaEncryption = MediaEncryption();
  final _recorder = AudioRecorder();
  final _picker = ImagePicker();
  final Map<String, AudioPlayer> _players = {};
  final Map<String, VideoPlayerController> _videos = {};
  final Map<String, Future<VideoPlayerController>> _videoFutures = {};
  final Set<String> _expandedCircles = {};

  bool _circleWindowOpen = false;
  bool _circlePaused = false;
  Offset _circleWindowPosition = const Offset(24, 120);
  OverlayEntry? _circleEntry;
  _CircleRecorderHandle? _circleHandle;

  final Map<String, Future<File?>> _mediaFiles = {};
  List<SvyazMessage> _messages = [];
  final Set<String> _selectedMessageIds = {};
  bool get _selectionMode => _selectedMessageIds.isNotEmpty;
  int? _pinnedMessageId;
  List<int> _pinnedIds = [];
  int _pinnedCursor = 0;
  double _pinnedBarHeight = 0;
  double _composerHeight = 96;
  bool _sending = false, _recording = false;
  bool _circleMode = false;
  bool _circleFront = true;
  bool _recordGestureCancelled = false;
  String? _voiceRecordingPath;
  File? _selectedImage;
  String? _chatWallpaperPath;
  String? _replyToServerId;
  String? _replyPreview;
  String? _localPeerName;
  DateTime? _recordStarted;
  Set<String> _emojiFavorites = {};
  String _quickReaction = '❤️';
  Timer? _refreshTimer;
  String get _conversationId => widget.conversation['id'].toString();
  int get _peerId =>
      int.tryParse('${widget.conversation['peerId'] ?? ''}') ?? 0;
  bool get _isGroup => widget.conversation['isGroup'] == true;
  bool get _canSend => _isGroup || _peerId > 0;
  String get _recipientId => _isGroup ? 'group' : '$_peerId';

  @override
  void initState() {
    super.initState();
    _input.addListener(_onComposerChanged);
    _inputFocus.addListener(_onComposerChanged);
    _CirclePlayback.active.addListener(_pauseVoiceOnCircle);
    _loadCircleLens();
    _load();
    _loadLocalPeerName();
    _loadEmojiPreferences();
    _loadChatWallpaper();
    _network.connectRealtime(
      (message) async {
        if (!mounted || message.conversationId != _conversationId) return;
        await _db.saveMessage(message);
        if (message.senderId != '${widget.currentUserId}' &&
            message.serverId != null) {
          try {
            await _network.acknowledgeMessage(message.serverId!, read: true);
          } catch (_) {}
        }
        await _load(remote: false);
      },
      onMessageUpdated: (message) async {
        if (!mounted || message.conversationId != _conversationId) return;
        await _db.saveMessage(message);
        await _load(remote: false);
      },
      onMessageDeleted: (message) async {
        if (!mounted || message.conversationId != _conversationId) return;
        await _db.saveMessage(message);
        await _load(remote: false);
      },
      onReactions: (messageId, reactions) async {
        if (!mounted) return;
        SvyazMessage? target;
        for (final candidate in _messages) {
          if (candidate.serverId == messageId) {
            target = candidate;
            break;
          }
        }
        if (target == null) return;
        final stored = await _db.message(target.id);
        if (stored == null) return;
        await _db.saveMessage(stored.copyWith(reactions: reactions));
        await _load(remote: false);
      },
      onCallEvent: (event) async {
        if (!mounted || event['type'] != 'call_incoming') return;
        final call = event['call'];
        if (call is! Map || '${call['conversationId']}' != _conversationId)
          return;
        final callId = '${call['id'] ?? ''}';
        if (callId.isEmpty) return;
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
          ),
        );
        if (!mounted) return;
        try {
          if (accept == true) {
            await _network.answerCall(callId);
            if (!mounted) return;
            await Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => CallScreen(
                      callId: callId,
                      callType: '${call['callType'] ?? 'audio'}',
                      peerName: '${call['callerName'] ?? 'Собеседник'}',
                      isCaller: false,
                    )));
          } else {
            await _network.declineCall(callId);
          }
        } catch (e) {
          if (mounted)
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('Ошибка звонка: $e')));
        }
      },
    );
    _refreshTimer = Timer.periodic(const Duration(seconds: 4), (_) async {
      await _flushOutbox();
      await _load(remote: true);
    });
  }

  Future<void> _load({bool remote = true}) async {
    final hadScrollPosition = _scroll.hasClients;
    final wasNearBottom = !hadScrollPosition ||
        (_scroll.position.maxScrollExtent - _scroll.position.pixels < 120);
    try {
      if (remote) {
        final remoteMessages = await _network.fetchMessages(_conversationId);
        await _refreshPinnedMessage();
        for (final m in remoteMessages) {
          await _db.saveMessage(m);
          if (m.senderId != '${widget.currentUserId}' && m.serverId != null) {
            try {
              await _network.acknowledgeMessage(m.serverId!, read: true);
            } catch (_) {}
          }
        }
      }
      final local = await _db.messages(_conversationId);
      final displayed = <SvyazMessage>[];
      for (final message in local) {
        try {
          displayed.add(await _encryption.decryptMessage(
            message,
            currentUserId: widget.currentUserId,
          ));
        } catch (_) {
          displayed.add(
              message.copyWith(body: '🔒 Не удалось расшифровать сообщение'));
        }
      }
      if (!mounted) return;
      setState(() => _messages = displayed);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients || !wasNearBottom) return;
        final target = _scroll.position.maxScrollExtent;
        if (!hadScrollPosition) {
          _scroll.jumpTo(target);
        } else {
          _scroll.animateTo(
            target,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        }
      });
    } catch (_) {
      final local = await _db.messages(_conversationId);
      final displayed = <SvyazMessage>[];
      for (final message in local) {
        try {
          displayed.add(await _encryption.decryptMessage(
            message,
            currentUserId: widget.currentUserId,
          ));
        } catch (_) {
          displayed.add(
              message.copyWith(body: '🔒 Не удалось расшифровать сообщение'));
        }
      }
      if (mounted) setState(() => _messages = displayed);
    }
  }

  String get _wallpaperSettingKey => 'chat_wallpaper_$_conversationId';

  Future<void> _loadChatWallpaper() async {
    final path = await _db.getSetting(_wallpaperSettingKey);
    if (!mounted) return;
    if (path != null && path.isNotEmpty && await File(path).exists()) {
      setState(() => _chatWallpaperPath = path);
    }
  }

  Future<void> _chooseChatWallpaper() async {
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 88,
        maxWidth: 1800,
      );
      if (picked == null) return;
      final directory = await getApplicationDocumentsDirectory();
      final extension = picked.path.contains('.')
          ? picked.path.split('.').last.toLowerCase()
          : 'jpg';
      final destination = File(
        '${directory.path}/chat_wallpaper_${_conversationId.hashCode}.$extension',
      );
      await File(picked.path).copy(destination.path);
      await _db.setting(_wallpaperSettingKey, destination.path);
      if (mounted) setState(() => _chatWallpaperPath = destination.path);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось установить обои: $e')),
      );
    }
  }

  Future<void> _resetChatWallpaper() async {
    await _db.setting(_wallpaperSettingKey, '');
    if (mounted) setState(() => _chatWallpaperPath = null);
  }

  Future<void> _showChatAppearanceMenu() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Pal.c(0xFF211820),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(
            title: Text('Оформление чата',
                style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('Обои сохраняются отдельно для этого чата'),
          ),
          ListTile(
            leading: const Icon(Icons.wallpaper),
            title: const Text('Выбрать обои'),
            onTap: () {
              Navigator.pop(ctx);
              _chooseChatWallpaper();
            },
          ),
          if (_chatWallpaperPath != null)
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: const Text('Вернуть стандартный фон'),
              onTap: () {
                Navigator.pop(ctx);
                _resetChatWallpaper();
              },
            ),
        ]),
      ),
    );
  }

  Future<void> _refreshPinnedMessage() async {
    try {
      final id = await _network.fetchPinnedMessage(_conversationId);
      if (mounted && id != _pinnedMessageId) {
        setState(() => _pinnedMessageId = id);
      }
    } catch (_) {}
    await _loadPinnedList();
  }

  /// Все закрепы чата, новые первыми (нужно для счётчика «#2» и перебора).
  Future<void> _loadPinnedList() async {
    try {
      final pins = await _network.fetchPinnedMessages(_conversationId);
      final entries = <MapEntry<int, int>>[];
      for (final entry in pins) {
        final raw = entry['message'];
        if (raw is! Map) continue;
        final id = int.tryParse('${raw['id']}');
        if (id == null) continue;
        entries.add(MapEntry(id, (entry['pinnedAt'] as num?)?.toInt() ?? 0));
      }
      entries.sort((a, b) => b.value.compareTo(a.value));
      if (!mounted) return;
      setState(() {
        _pinnedIds = entries.map((e) => e.key).toList();
        if (_pinnedCursor >= _pinnedIds.length) _pinnedCursor = 0;
      });
    } catch (_) {}
  }

  int? get _barPinnedId {
    if (_pinnedMessageId == null) return null;
    if (_pinnedIds.isEmpty) return _pinnedMessageId;
    return _pinnedIds[_pinnedCursor % _pinnedIds.length];
  }

  SvyazMessage? _localByServerId(int? id) {
    if (id == null) return null;
    for (final m in _messages) {
      if (m.serverId == '$id') return m;
    }
    return null;
  }

  Future<void> _unpinCurrent() async {
    try {
      final currentId = _pinnedMessageId;
      if (currentId != null) {
        await _network.removePinnedMessage(_conversationId, '$currentId');
        await _network.unpinMessage(_conversationId);
      }
      if (mounted) {
        setState(() {
          _pinnedMessageId = null;
          _pinnedIds = [];
          _pinnedCursor = 0;
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ошибка: $e')),
      );
    }
  }

  Widget? _pinnedThumb(SvyazMessage m, double size) {
    final placeholder = ColoredBox(
      color: Pal.c(0xFF3A1626),
      child: Icon(Icons.photo_outlined, color: kComposerIcon, size: size * 0.5),
    );
    if (m.messageType == 'image') {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: size,
          height: size,
          child: FutureBuilder<File?>(
            future: _mediaFiles.putIfAbsent(m.id, () => _mediaFile(m)),
            builder: (context, snap) {
              final file = snap.data;
              if (file == null) return placeholder;
              return Image.file(
                file,
                fit: BoxFit.cover,
                cacheWidth: 140,
                errorBuilder: (_, __, ___) => placeholder,
              );
            },
          ),
        ),
      );
    }
    if (m.messageType == 'circle' || m.messageType == 'video') {
      final round = m.messageType == 'circle';
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Pal.c(0xFF3A1626),
          shape: round ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: round ? null : BorderRadius.circular(8),
          border: Border.all(color: kComposerBorder),
        ),
        child: Icon(
          Icons.play_arrow_rounded,
          color: kComposerIcon,
          size: size * 0.55,
        ),
      );
    }
    return null;
  }

  Widget _pinnedSegments() {
    final n = _pinnedIds.length.clamp(1, 4).toInt();
    final cur =
        _pinnedIds.isEmpty ? 0 : (_pinnedCursor % _pinnedIds.length) % n;
    return SizedBox(
      width: 3,
      height: 34,
      child: Column(
        children: [
          for (var i = 0; i < n; i++) ...[
            if (i > 0) const SizedBox(height: 2),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: i == cur ? kChatPink : kChatPink.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Плашка закрепа поверх чата (как в Telegram).
  Widget _buildPinnedBar() {
    final message = _localByServerId(_barPinnedId);
    final multiple = _pinnedIds.length > 1;
    final thumb = message == null ? null : _pinnedThumb(message, 36);
    final title = multiple
        ? 'Закреплённое сообщение #${(_pinnedCursor % _pinnedIds.length) + 1}'
        : 'Закреплённое сообщение';
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: kComposerBorder, width: 0.8),
          boxShadow: [
            BoxShadow(color: Pal.c(0x33D0005B), blurRadius: 14),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Material(
              color: kComposerSurface,
              child: InkWell(
                onTap: _jumpToPinnedMessage,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 2, 6),
                  child: Row(
                    children: [
                      _pinnedSegments(),
                      const SizedBox(width: 10),
                      if (thumb != null) ...[
                        thumb,
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: kChatPink,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              _pinnedMessagePreview,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Pal.foreground,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: multiple ? 'Все закрепы' : 'Открепить',
                        visualDensity: VisualDensity.compact,
                        constraints:
                            const BoxConstraints(minWidth: 38, minHeight: 38),
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          multiple
                              ? Icons.format_list_bulleted_rounded
                              : Icons.close_rounded,
                          size: 20,
                          color: kComposerIcon,
                        ),
                        onPressed:
                            multiple ? _showPinnedMessages : _unpinCurrent,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _floatingCard({required EdgeInsets padding, required Widget child}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: kComposerBorder, width: 0.8),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Container(
              color: kComposerSurface,
              padding: padding,
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReplyBar() {
    return _floatingCard(
      padding: const EdgeInsets.fromLTRB(10, 6, 2, 6),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 32,
            decoration: BoxDecoration(
              color: kChatPink,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ответ',
                  style: TextStyle(
                    color: kChatPink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  _replyPreview ?? 'Сообщение',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Pal.foreground, fontSize: 14),
                ),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() {
              _replyToServerId = null;
              _replyPreview = null;
            }),
            icon: Icon(
              Icons.close_rounded,
              size: 20,
              color: kComposerIcon,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedImageBar() {
    return _floatingCard(
      padding: const EdgeInsets.fromLTRB(8, 8, 2, 8),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.file(
              _selectedImage!,
              width: 56,
              height: 56,
              fit: BoxFit.cover,
              cacheWidth: 200,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Фото готово к отправке',
              style: TextStyle(color: Pal.foreground, fontSize: 14),
            ),
          ),
          IconButton(
            tooltip: 'Убрать фото',
            onPressed:
                _sending ? null : () => setState(() => _selectedImage = null),
            icon: Icon(Icons.close_rounded, color: kComposerIcon),
          ),
        ],
      ),
    );
  }

  String _pinnedTimeLabel(DateTime d) {
    final now = DateTime.now();
    final hm =
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (d.year == now.year && d.month == now.month && d.day == now.day) {
      return hm;
    }
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')} $hm';
  }

  String _pinnedCountTitle(int n) {
    if (n <= 1) return 'Закреплённое сообщение';
    final mod10 = n % 10;
    final mod100 = n % 100;
    final word = (mod10 == 1 && mod100 != 11)
        ? 'закреплённое сообщение'
        : (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14))
            ? 'закреплённых сообщения'
            : 'закреплённых сообщений';
    return '$n $word';
  }

  Future<void> _scrollToMessage(String serverId) async {
    var matches = _messages.where((m) => m.serverId == serverId);
    if (matches.isEmpty) {
      // A pinned message may be older than the latest 1000-message window.
      // Fetch it directly by ID and merge it into the local history.
      try {
        final remote = await _network.fetchMessage(_conversationId, serverId);
        await _db.saveMessage(remote);
        final decrypted = await _encryption.decryptMessage(
          remote,
          currentUserId: widget.currentUserId,
        );
        if (!mounted) return;
        setState(() {
          _messages = [..._messages, decrypted]
            ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
        });
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        matches = _messages.where((m) => m.serverId == serverId);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text(
                    'Не удалось загрузить это сообщение. Возможно, оно удалено.')),
          );
        }
        return;
      }
    }
    if (matches.isEmpty) return;
    final message = matches.first;
    final key = _messageKeys.putIfAbsent(message.id, GlobalKey.new);
    BuildContext? targetContext = key.currentContext;

    // ListView.builder creates children lazily. Walk the scroll extent in
    // bounded increments until the target row is built instead of guessing
    // its position from a fixed message height (media bubbles vary greatly).
    if (targetContext == null && _scroll.hasClients) {
      final position = _scroll.position;
      final maxExtent = position.maxScrollExtent;
      final estimatedIndex = _messages.indexOf(message);
      final fraction =
          _messages.length <= 1 ? 0.0 : estimatedIndex / (_messages.length - 1);
      final roughTarget = (maxExtent * fraction).clamp(0.0, maxExtent);
      final step = (position.viewportDimension * 0.72).clamp(240.0, 620.0);
      final startOffset = position.pixels;
      final direction = roughTarget >= startOffset ? 1.0 : -1.0;
      var offset = roughTarget;
      await _scroll.animateTo(
        offset,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
      await WidgetsBinding.instance.endOfFrame;
      targetContext = key.currentContext;

      // If the estimate lands outside the row, progressively scan nearby
      // viewports. This also handles unusually tall media messages.
      for (var attempt = 0; targetContext == null && attempt < 18; attempt++) {
        final next = (offset + direction * step)
            .clamp(0.0, _scroll.position.maxScrollExtent)
            .toDouble();
        if ((next - offset).abs() < 1) {
          final opposite = direction > 0 ? -1.0 : 1.0;
          final alternate = (offset + opposite * step)
              .clamp(0.0, _scroll.position.maxScrollExtent)
              .toDouble();
          if ((alternate - offset).abs() < 1) break;
          offset = alternate;
        } else {
          offset = next;
        }
        _scroll.jumpTo(offset);
        await WidgetsBinding.instance.endOfFrame;
        targetContext = key.currentContext;
      }
    }

    if (targetContext == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'Не удалось прокрутить к сообщению. Попробуйте обновить историю.')),
        );
      }
      return;
    }

    await Scrollable.ensureVisible(
      targetContext,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeInOut,
      alignment: 0.35,
    );
    if (!mounted) return;
    setState(() => _highlightedMessageId = message.id);
    Future<void>.delayed(const Duration(milliseconds: 1700), () {
      if (mounted && _highlightedMessageId == message.id) {
        setState(() => _highlightedMessageId = null);
      }
    });
  }

  String get _pinnedMessagePreview {
    final m = _localByServerId(_barPinnedId);
    if (m == null) return 'Сообщение';
    return _previewInfoOf(m).text;
  }

  void _jumpToPinnedMessage() {
    final id = _barPinnedId;
    if (id != null) _scrollToMessage('$id');
    if (_pinnedIds.length > 1) {
      setState(() => _pinnedCursor = (_pinnedCursor + 1) % _pinnedIds.length);
    }
  }

  Future<void> _togglePin(SvyazMessage message) async {
    final serverId = message.serverId;
    final id = int.tryParse(serverId ?? '');
    if (id == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Сообщение ещё не синхронизировано.')),
      );
      return;
    }
    try {
      final pins = await _network.fetchPinnedMessages(_conversationId);
      final alreadyPinned = pins.any((entry) {
        final raw = entry['message'];
        return raw is Map && '${raw['id']}' == '$id';
      });
      if (alreadyPinned) {
        await _network.removePinnedMessage(_conversationId, '$id');
        if (_pinnedMessageId == id) {
          await _network.unpinMessage(_conversationId);
          if (mounted) setState(() => _pinnedMessageId = null);
        }
      } else {
        await _network.addPinnedMessage(_conversationId, '$id');
        // Keep the legacy single-pin banner pointing at the latest pin.
        await _network.pinMessage(_conversationId, '$id');
        if (mounted) setState(() => _pinnedMessageId = id);
      }
      await _loadPinnedList();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось изменить закрепление: $e')),
      );
    }
  }

  Future<void> _showPinnedMessages() async {
    try {
      final pins = await _network.fetchPinnedMessages(_conversationId);
      if (!mounted) return;
      final rows = <Map<String, Object>>[];
      for (final entry in pins) {
        final raw = entry['message'];
        if (raw is! Map) continue;
        rows.add({
          'id': '${raw['id'] ?? ''}',
          'pinnedAt': (entry['pinnedAt'] as num?)?.toInt() ?? 0,
        });
      }
      rows.sort(
        (a, b) => (b['pinnedAt'] as int).compareTo(a['pinnedAt'] as int),
      );
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        backgroundColor: Pal.c(0xFF1A0D13),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (sheetContext) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Text(
                    _pinnedCountTitle(rows.length),
                    style: TextStyle(
                      color: Pal.foreground,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (rows.isEmpty)
                  Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'Закреплённых сообщений нет',
                      style: TextStyle(color: kComposerHint),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: rows.length,
                      separatorBuilder: (_, __) => Divider(
                        height: 1,
                        indent: 72,
                        color: Pal.c(0x22FFFFFF),
                      ),
                      itemBuilder: (_, index) {
                        final id = rows[index]['id'] as String;
                        final local = _localByServerId(int.tryParse(id));
                        final info =
                            local == null ? null : _previewInfoOf(local);
                        final thumb =
                            local == null ? null : _pinnedThumb(local, 44);
                        return InkWell(
                          onTap: () {
                            Navigator.pop(sheetContext);
                            _scrollToMessage(id);
                          },
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
                            child: Row(
                              children: [
                                thumb ??
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        color: Pal.c(0xFF3A1626),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Icon(
                                        info?.icon ?? Icons.push_pin_rounded,
                                        color: kChatPink,
                                        size: 22,
                                      ),
                                    ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        info?.text ?? 'Сообщение',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Pal.foreground,
                                          fontSize: 15,
                                        ),
                                      ),
                                      if (local != null)
                                        Text(
                                          _pinnedTimeLabel(local.createdAt),
                                          style: TextStyle(
                                            color: kComposerHint,
                                            fontSize: 12,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Открепить',
                                  icon: Icon(
                                    Icons.close_rounded,
                                    color: kComposerIcon,
                                  ),
                                  onPressed: () async {
                                    await _network.removePinnedMessage(
                                      _conversationId,
                                      id,
                                    );
                                    if (_pinnedMessageId?.toString() == id) {
                                      await _network
                                          .unpinMessage(_conversationId);
                                      if (mounted) {
                                        setState(() => _pinnedMessageId = null);
                                      }
                                    }
                                    await _loadPinnedList();
                                    if (_pinnedMessageId == null &&
                                        _pinnedIds.isNotEmpty) {
                                      try {
                                        final next = _pinnedIds.first;
                                        await _network.pinMessage(
                                          _conversationId,
                                          '$next',
                                        );
                                        if (mounted) {
                                          setState(
                                            () => _pinnedMessageId = next,
                                          );
                                        }
                                      } catch (_) {}
                                    }
                                    if (sheetContext.mounted) {
                                      Navigator.pop(sheetContext);
                                    }
                                    await _showPinnedMessages();
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось открыть закрепы: $e')),
      );
    }
  }

  String _replyQuoteText(SvyazMessage message) {
    for (final item in _messages) {
      if (item.serverId == message.replyTo) {
        if (item.messageType == 'text') {
          return item.body.trim().isEmpty
              ? 'Текстовое сообщение'
              : item.body.trim();
        }
        return switch (item.messageType) {
          'image' => 'Фотография',
          'video' => 'Видео',
          'circle' => 'Видеокружок',
          'voice' => 'Голосовое сообщение',
          'location' => 'Геопозиция',
          _ => 'Вложение',
        };
      }
    }
    return 'Исходное сообщение недоступно';
  }

  String _replyPreviewText(SvyazMessage message) =>
      _previewInfoOf(message).text;

  void _replyToMessage(SvyazMessage message) {
    if (message.serverId == null) return;
    setState(() {
      _replyToServerId = message.serverId;
      _replyPreview = _replyPreviewText(message);
    });
    HapticFeedback.selectionClick();
  }

  Future<void> _flushOutbox() async {
    try {
      final queued = await _db.dueQueue();
      for (final row in queued) {
        final id = row['message_id']?.toString();
        if (id == null) continue;
        final message = await _db.message(id);
        if (message == null) {
          await _db.removeQueue(id);
          continue;
        }
        try {
          final sent = await _network.sendMessage(message);
          await _db.saveMessage(sent);
          await _db.removeQueue(id);
        } catch (_) {
          final attempts = (row['attempts'] as int? ?? 0) + 1;
          await _db.retry(id, attempts);
        }
      }
    } catch (_) {}
  }

  Future<void> _loadLocalPeerName() async {
    if (_isGroup || _peerId <= 0) return;
    final name = await _db.getSetting('contact_name_$_peerId');
    if (mounted && name != null && name.isNotEmpty)
      setState(() => _localPeerName = name);
  }

  Future<void> _loadEmojiPreferences() async {
    final favorites = await _db.getSetting('emoji_favorites');
    final quick = await _db.getSetting('quick_reaction');
    if (!mounted) return;
    setState(() {
      _emojiFavorites =
          (favorites ?? '').split(',').where(isSvyazEmoji).toSet();
      if (quick != null && (isSvyazEmoji(quick) || quick.isNotEmpty)) {
        _quickReaction = quick;
      }
    });
  }

  Future<void> _saveEmojiFavorites(Set<String> values) async {
    setState(() => _emojiFavorites = values);
    await _db.setting('emoji_favorites', values.join(','));
  }

  Future<String?> _pickCustomEmoji() => SvyazEmojiPicker.show(
        context,
        favorites: _emojiFavorites,
        onFavoritesChanged: _saveEmojiFavorites,
      );

  void _insertCustomEmoji(String code) {
    if (!isSvyazEmoji(code)) return;
    final value = _input.value;
    final selection = value.selection;
    final start = selection.isValid
        ? selection.start.clamp(0, value.text.length).toInt()
        : value.text.length;
    final end = selection.isValid
        ? selection.end.clamp(0, value.text.length).toInt()
        : value.text.length;
    final marker = _EmojiTextController.charFor(code);
    if (marker.isEmpty) return;
    final text = value.text.replaceRange(start, end, marker);
    final cursor = start + marker.length;
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: cursor),
    );
  }

  Widget _locationBubble(SvyazMessage message) {
    try {
      final data = jsonDecode(message.body) as Map<String, dynamic>;
      final lat = (data['lat'] as num).toDouble();
      final lng = (data['lng'] as num).toDouble();
      if (lat < -90 || lat > 90 || lng < -180 || lng > 180) {
        throw const FormatException('Invalid coordinates');
      }
      final title = '${data['title'] ?? 'Место'}';
      final description = '${data['description'] ?? ''}';
      return SizedBox(
        width: 250,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            height: 92,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              gradient: LinearGradient(
                colors: [Pal.c(0xFF351322), Pal.c(0xFF171017)],
              ),
            ),
            child: Center(
              child:
                  Icon(Icons.location_on, size: 42, color: Pal.c(0xFFD36A8D)),
            ),
          ),
          const SizedBox(height: 8),
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          if (description.isNotEmpty)
            Text(description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Pal.fg(0.7), fontSize: 12)),
          Text('${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}',
              style: TextStyle(color: Pal.fg(0.54), fontSize: 10)),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => MapsScreen(
                  initialLatitude: lat,
                  initialLongitude: lng,
                ),
              ),
            ),
            icon: const Icon(Icons.map_outlined, size: 16),
            label: const Text('Открыть на карте'),
          ),
        ]),
      );
    } catch (_) {
      return Text('Не удалось прочитать геопозицию',
          style: TextStyle(color: Pal.fg(0.7)));
    }
  }

  Widget _messageBody(SvyazMessage message) {
    if (message.messageType == 'location') return _locationBubble(message);
    final marker = RegExp(r'svyaz_emoji:(s[1-5]_\d{2})');
    final matches = marker.allMatches(message.body).toList();
    if (matches.isNotEmpty && message.messageType == 'text') {
      if (matches.length == 1 &&
          message.body.trim() == matches.first.group(0)) {
        final code = matches.first.group(1)!;
        return Image.asset(svyazEmojiAsset(code),
            width: 116,
            height: 116,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => Text(message.body));
      }
      final spans = <InlineSpan>[];
      var offset = 0;
      for (final match in matches) {
        if (match.start > offset)
          spans
              .add(TextSpan(text: message.body.substring(offset, match.start)));
        final code = match.group(1)!;
        if (isSvyazEmoji(code)) {
          spans.add(WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Image.asset(svyazEmojiAsset(code),
                      width: 28,
                      height: 28,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink()))));
        } else {
          spans.add(TextSpan(text: match.group(0)));
        }
        offset = match.end;
      }
      if (offset < message.body.length)
        spans.add(TextSpan(text: message.body.substring(offset)));
      return Text.rich(TextSpan(children: spans));
    }
    return _mediaBubble(message);
  }

  Widget _reactionContent(String value) {
    const prefix = '~';
    if (value.startsWith(prefix)) {
      final code = value.substring(prefix.length);
      if (isSvyazEmoji(code)) {
        return Image.asset(svyazEmojiAsset(code), width: 22, height: 22);
      }
    }
    return Text(value, style: const TextStyle(fontSize: 16));
  }

  Future<void> _messageActions(SvyazMessage m, bool mine) async {
    HapticFeedback.selectionClick();

    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final tap = _messageTapPosition ??
        Offset(overlay.size.width / 2, overlay.size.height / 2);
    final action = await showMenu<String>(
      context: context,
      color: Pal.c(0xFF211820),
      elevation: 12,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(tap.dx, tap.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'reply',
          height: 42,
          child: Row(children: [
            Icon(Icons.reply, size: 19, color: Pal.c(0xFFD36A8D)),
            SizedBox(width: 12),
            Text('Ответить'),
          ]),
        ),
        if (m.messageType == 'text' && m.body.isNotEmpty)
          const PopupMenuItem(
            value: 'copy',
            height: 42,
            child: Row(children: [
              Icon(Icons.copy, size: 19),
              SizedBox(width: 12),
              Text('Копировать'),
            ]),
          ),
        const PopupMenuItem(
          value: 'info',
          height: 42,
          child: Row(children: [
            Icon(Icons.info_outline, size: 19),
            SizedBox(width: 12),
            Text('Информация'),
          ]),
        ),
        const PopupMenuItem(
          value: 'forward',
          height: 42,
          child: Row(children: [
            Icon(Icons.forward_outlined, size: 19),
            SizedBox(width: 12),
            Text('Переслать'),
          ]),
        ),
        if (m.messageType == 'text' && m.body.trim().isNotEmpty)
          const PopupMenuItem(
            value: 'calendar',
            height: 42,
            child: Row(children: [
              Icon(Icons.event_outlined, size: 19),
              SizedBox(width: 12),
              Text('Создать событие'),
            ]),
          ),
        if (mine && m.serverId != null && m.messageType == 'text')
          const PopupMenuItem(
            value: 'edit',
            height: 42,
            child: Row(children: [
              Icon(Icons.edit_outlined, size: 19),
              SizedBox(width: 12),
              Text('Редактировать'),
            ]),
          ),
        if (mine && m.serverId != null)
          const PopupMenuItem(
            value: 'delete',
            height: 42,
            child: Row(children: [
              Icon(Icons.delete_outline, size: 19, color: Colors.redAccent),
              SizedBox(width: 12),
              Text('Удалить'),
            ]),
          ),
        if (m.serverId != null)
          PopupMenuItem(
            value: 'pin',
            height: 42,
            child: Row(children: [
              Icon(
                _pinnedMessageId == int.tryParse(m.serverId!)
                    ? Icons.push_pin
                    : Icons.push_pin_outlined,
                size: 19,
              ),
              const SizedBox(width: 12),
              Text(
                _pinnedMessageId == int.tryParse(m.serverId!)
                    ? 'Открепить'
                    : 'Закрепить',
              ),
            ]),
          ),
        const PopupMenuItem(
          value: 'select',
          height: 42,
          child: Row(children: [
            Icon(Icons.checklist_outlined, size: 19),
            SizedBox(width: 12),
            Text('Выбрать'),
          ]),
        ),
        const PopupMenuItem(
          value: 'react',
          height: 42,
          child: Row(children: [
            Icon(Icons.add_reaction_outlined, size: 19),
            SizedBox(width: 12),
            Text('Поставить реакцию'),
          ]),
        ),
      ],
    );
    if (!mounted || action == null) return;
    if (action.startsWith('quick:')) {
      if (m.serverId == null) return;
      try {
        await _network.addReaction(m.serverId!, action.substring(6));
        await _load();
      } catch (e) {
        if (mounted)
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$e')));
      }
      return;
    }
    if (action == 'select') {
      setState(() => _selectedMessageIds.add(m.id));
      return;
    }
    if (action == 'copy') {
      if (m.messageType == 'text' && m.body.isNotEmpty) {
        await Clipboard.setData(ClipboardData(text: m.body));
      }
      return;
    }
    if (action == 'info') {
      if (!mounted) return;
      final localTime = m.createdAt.toLocal();
      final date =
          '${localTime.day.toString().padLeft(2, '0')}.${localTime.month.toString().padLeft(2, '0')}.${localTime.year}';
      final time =
          '${localTime.hour.toString().padLeft(2, '0')}:${localTime.minute.toString().padLeft(2, '0')}';
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: Pal.c(0xFF211820),
          title: Text('Информация о сообщении',
              style: TextStyle(color: Pal.foreground)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _infoLine('Дата', date),
              _infoLine('Время', time),
              _infoLine('Тип', m.messageType),
              _infoLine('Статус', m.status.name),
              _infoLine('Транспорт', m.transport.name),
              _infoLine('Шифрование', m.encrypted ? 'Включено' : 'Не отмечено'),
              if (m.editedAt != null)
                _infoLine(
                    'Изменено',
                    DateTime.fromMillisecondsSinceEpoch(m.editedAt!)
                        .toLocal()
                        .toString()
                        .substring(0, 16)),
              if (m.serverId != null) _infoLine('ID', m.serverId!),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Закрыть'))
          ],
        ),
      );
      return;
    }
    if (action == 'forward') {
      await _forwardMessage(m);
      return;
    }
    if (action == 'calendar') {
      final title = m.body.trim().split(RegExp(r'\s+')).take(8).join(' ');
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CalendarScreen(
          prefillTitle:
              title.length > 80 ? '${title.substring(0, 77)}…' : title,
          prefillDescription: m.body,
        ),
      ));
      return;
    }
    if (action == 'reply') {
      if (m.serverId == null) return;
      setState(() {
        _replyToServerId = m.serverId;
        _replyPreview = _replyPreviewText(m);
      });
      return;
    }
    if (action == 'edit') {
      await _editMessage(m);
      return;
    }
    if (action == 'delete') {
      await _deleteMessage(m);
      return;
    }
    if (action == 'react') {
      await _chooseReaction(m);
      return;
    }
    if (action == 'pin') {
      await _togglePin(m);
    }
  }

  Widget _infoLine(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: 92,
                child: Text(label,
                    style:
                        TextStyle(color: Pal.fg(0.54), fontSize: 12))),
            Expanded(
                child: SelectableText(value,
                    style: TextStyle(color: Pal.foreground, fontSize: 12))),
          ],
        ),
      );

  void _toggleMessageSelection(SvyazMessage message) {
    setState(() {
      if (!_selectedMessageIds.add(message.id))
        _selectedMessageIds.remove(message.id);
    });
  }

  Future<void> _copySelectedMessages() async {
    final selected =
        _messages.where((m) => _selectedMessageIds.contains(m.id)).toList();
    final text =
        selected.map((m) => m.body).where((v) => v.isNotEmpty).join('\n');
    if (text.isNotEmpty) await Clipboard.setData(ClipboardData(text: text));
    setState(() => _selectedMessageIds.clear());
  }

  Future<void> _deleteSelectedMessages() async {
    final selected =
        _messages.where((m) => _selectedMessageIds.contains(m.id)).toList();
    if (selected.isEmpty) return;
    if (selected.any(
        (m) => m.senderId != '${widget.currentUserId}' || m.serverId == null)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Можно удалить только свои синхронизированные сообщения.')));
      return;
    }
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              backgroundColor: Pal.c(0xFF211820),
              title: const Text('Удалить выбранные сообщения?'),
              content: Text('Будет удалено: ${selected.length}'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Отмена')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Удалить'))
              ],
            ));
    if (confirmed != true) return;
    for (final message in selected) {
      await _network.deleteMessage(message.serverId!);
    }
    if (mounted) setState(() => _selectedMessageIds.clear());
    await _load();
  }

  Future<void> _forwardMessage(SvyazMessage message) async {
    if (message.messageType != 'text' && message.attachmentId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Этот тип сообщения пока нельзя переслать.')),
      );
      return;
    }
    try {
      final chats = await _network.conversations();
      final destinations =
          chats.where((c) => '${c['id']}' != _conversationId).toList();
      if (!mounted) return;
      if (destinations.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Нет другого чата для пересылки.')),
        );
        return;
      }
      final target = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        backgroundColor: Pal.c(0xFF211820),
        builder: (ctx) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Переслать в…',
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ),
              ...destinations.map((c) => ListTile(
                    leading: CircleAvatar(
                      backgroundColor: Pal.c(0xFF451326),
                      child: Icon(
                          c['isGroup'] == true ? Icons.groups : Icons.person),
                    ),
                    title: Text('${c['title'] ?? c['peerUsername'] ?? 'Чат'}'),
                    subtitle:
                        Text(c['isGroup'] == true ? 'Группа' : 'Личный чат'),
                    onTap: () => Navigator.pop(ctx, c),
                  )),
            ],
          ),
        ),
      );
      if (target == null || !mounted) return;
      final targetId = '${target['id']}';
      final group = target['isGroup'] == true;
      final peerId = int.tryParse('${target['peerId'] ?? ''}') ?? 0;
      final outgoingId =
          '${widget.currentUserId}_${DateTime.now().microsecondsSinceEpoch}';
      late final SvyazMessage outgoing;
      if (message.attachmentId != null) {
        File? plaintext;
        File? forwardSource;
        EncryptedMediaPayload? payload;
        try {
          plaintext = await _mediaFile(message);
          if (plaintext == null)
            throw Exception('Не удалось расшифровать исходное вложение');
          final tempDir = await getTemporaryDirectory();
          final extension = message.messageType == 'image'
              ? 'jpg'
              : message.messageType == 'voice'
                  ? 'm4a'
                  : 'mp4';
          forwardSource = File(
              '${tempDir.path}/svyaz_forward_${DateTime.now().microsecondsSinceEpoch}.$extension');
          await plaintext.copy(forwardSource.path);
          payload = await _mediaEncryption.encryptFile(
            source: forwardSource,
            currentUserId: widget.currentUserId,
            isGroup: group,
            peerId: peerId,
            conversationId: targetId,
            mediaType: message.messageType,
          );
          final newAttachmentId = await _network.uploadMedia(
            payload.file,
            targetId,
            message.messageType,
          );
          outgoing = SvyazMessage(
            id: outgoingId,
            conversationId: targetId,
            senderId: '${widget.currentUserId}',
            recipientId: group ? 'group' : '$peerId',
            body: payload.manifest,
            createdAt: DateTime.now(),
            status: MessageStatus.pending,
            transport: MessageTransport.local,
            encrypted: true,
            attachmentId: newAttachmentId,
            messageType: message.messageType,
          );
        } finally {
          if (payload != null && await payload.file.exists())
            await payload.file.delete();
          if (forwardSource != null && await forwardSource.exists())
            await forwardSource.delete();
        }
      } else {
        final encrypted = await _encryption.encryptText(
          text: message.body,
          currentUserId: widget.currentUserId,
          isGroup: group,
          peerId: peerId,
          conversationId: targetId,
        );
        outgoing = SvyazMessage(
          id: outgoingId,
          conversationId: targetId,
          senderId: '${widget.currentUserId}',
          recipientId: group ? 'group' : '$peerId',
          body: encrypted,
          createdAt: DateTime.now(),
          status: MessageStatus.pending,
          transport: MessageTransport.local,
          encrypted: true,
          messageType: message.messageType,
        );
      }
      await _db.saveMessage(outgoing);
      await _db.queue(outgoing.id);
      await _flushOutbox();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Сообщение или вложение переслано.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось переслать: $e')),
        );
      }
    }
  }

  Future<void> _editMessage(SvyazMessage m) async {
    final c = TextEditingController(text: m.body);
    final value = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Изменить сообщение'),
                content: TextField(controller: c, autofocus: true, maxLines: 5),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Отмена')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, c.text.trim()),
                      child: const Text('Сохранить'))
                ]));
    c.dispose();
    if (value == null || value.isEmpty || m.serverId == null) return;
    try {
      final encrypted = await _encryption.encryptText(
          text: value,
          currentUserId: widget.currentUserId,
          isGroup: _isGroup,
          peerId: _peerId,
          conversationId: _conversationId);
      await _network.editMessage(m.serverId!, encrypted);
      await _load();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _deleteMessage(SvyazMessage m) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Удалить сообщение?'),
                content: const Text(
                    'Сообщение будет удалено у всех участников чата.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Отмена')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Удалить'))
                ]));
    if (ok != true || m.serverId == null) return;
    try {
      await _network.deleteMessage(m.serverId!);
      await _load();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _chooseReaction(SvyazMessage m) async {
    if (m.serverId == null) return;
    const choices = [
      '❤️',
      '😂',
      '👍',
      '👎',
      '🔥',
      '🥰',
      '😮',
      '😢',
      '🤡',
      '💀'
    ];
    final value = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Pal.c(0xFF211820),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              ...choices.map((e) => InkWell(
                    onTap: () => Navigator.pop(ctx, e),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(e, style: const TextStyle(fontSize: 28)),
                    ),
                  )),
              ActionChip(
                avatar: const Icon(Icons.emoji_emotions_outlined),
                label: const Text('Эмодзи свяzь'),
                onPressed: () => Navigator.pop(ctx, '__custom__'),
              ),
            ],
          ),
        ),
      ),
    );
    if (value == null) return;
    var reaction = value;
    if (value == '__custom__') {
      final code = await _pickCustomEmoji();
      if (code == null) return;
      reaction = '~$code';
    }
    try {
      await _network.addReaction(m.serverId!, reaction);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _startCall(String kind) async {
    if (_isGroup) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Групповые звонки пока не поддерживаются.')),
      );
      return;
    }
    try {
      final call = await _network.startCall(_conversationId, kind: kind);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => CallScreen(
                callId: '${call['id']}',
                callType: kind,
                peerName: _localPeerName ??
                    widget.conversation['peerDisplayName']?.toString() ??
                    'Собеседник',
                isCaller: true,
              )));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось начать звонок: $e')),
      );
    }
  }

  Future<void> _openPeerProfile() async {
    if (_isGroup) {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => GroupProfileScreen(
          conversation: widget.conversation,
          onOpenUser: _showUserProfile,
        ),
      ));
    } else if (_peerId > 0) {
      await _showUserProfile(_peerId);
    }
  }

  Future<void> _showUserProfile(int userId) async {
    if (userId <= 0) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => UserProfileScreen(
        userId: userId,
        onOpenChat: () => _openDirectChat(userId),
      ),
    ));
  }

  Future<void> _openDirectChat(int userId) async {
    try {
      final conversation = await _network.openDirectConversation(userId);
      if (!mounted) return;
      Navigator.of(context).pop();
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChatScreen(
            conversation: conversation, currentUserId: widget.currentUserId),
      ));
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Не удалось открыть личный чат: $e')));
    }
  }

  Future<void> _openMapShare() async {
    if (_sending || !_canSend) return;
    final place = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => const MapsScreen(shareMode: true)),
    );
    if (place == null || !mounted) return;
    await _sendLocation(place);
  }

  Future<void> _sendLocation(Map<String, dynamic> place) async {
    if (_sending || !_canSend) return;
    final lat = (place['lat'] as num?)?.toDouble();
    final lng = (place['lng'] as num?)?.toDouble();
    if (lat == null ||
        lng == null ||
        lat < -90 ||
        lat > 90 ||
        lng < -180 ||
        lng > 180) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Некорректные координаты')));
      return;
    }
    setState(() => _sending = true);
    try {
      final payload = jsonEncode({
        'version': 1,
        'title': (place['title'] ?? 'Место').toString(),
        'description': (place['description'] ?? '').toString(),
        'lat': lat,
        'lng': lng,
        'source': (place['source'] ?? 'saved').toString(),
      });
      final encryptedBody = await _encryption.encryptText(
        text: payload,
        currentUserId: widget.currentUserId,
        isGroup: _isGroup,
        peerId: _peerId,
        conversationId: _conversationId,
      );
      final message = SvyazMessage(
        id: '${widget.currentUserId}_${DateTime.now().microsecondsSinceEpoch}',
        conversationId: _conversationId,
        senderId: '${widget.currentUserId}',
        recipientId: _recipientId,
        body: encryptedBody,
        createdAt: DateTime.now(),
        status: MessageStatus.pending,
        transport: MessageTransport.local,
        encrypted: true,
        messageType: 'location',
      );
      await _db.saveMessage(message);
      await _db.queue(message.id);
      await _load(remote: false);
      await _flushOutbox();
      await _load();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Место не отправлено: $e')));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendText() async {
    final body = _input.wireText.trim();
    if (body.isEmpty ||
        _sending ||
        body.length > SvyazConfig.maxMessageLength ||
        !_canSend) return;
    HapticFeedback.lightImpact();
    setState(() => _sending = true);
    try {
      final encryptedBody = await _encryption.encryptText(
        text: body,
        currentUserId: widget.currentUserId,
        isGroup: _isGroup,
        peerId: _peerId,
        conversationId: _conversationId,
      );
      _input.clear();
      final message = SvyazMessage(
        id: '${widget.currentUserId}_${DateTime.now().microsecondsSinceEpoch}',
        conversationId: _conversationId,
        senderId: '${widget.currentUserId}',
        recipientId: _recipientId,
        body: encryptedBody,
        createdAt: DateTime.now(),
        status: MessageStatus.pending,
        transport: MessageTransport.local,
        encrypted: true,
        replyTo: _replyToServerId,
      );
      await _db.saveMessage(message);
      await _db.queue(message.id);
      if (mounted)
        setState(() {
          _replyToServerId = null;
          _replyPreview = null;
        });
      await _load(remote: false);
      await _flushOutbox();
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Сообщение не отправлено: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickImage() async {
    try {
      final picked = await _picker.pickImage(source: ImageSource.gallery);
      if (picked != null && mounted) {
        setState(() => _selectedImage = File(picked.path));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось выбрать фото: $e')),
      );
    }
  }

  Future<void> _pasteImageFromClipboard() async {
    try {
      const channel = MethodChannel('com.svyaz/clipboard');
      final path = await channel.invokeMethod<String>('readImage');
      if (path == null || path.isEmpty) return;
      final file = File(path);
      if (!await file.exists()) return;
      if (mounted) setState(() => _selectedImage = file);
    } on PlatformException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось вставить фото: ${e.message}')),
      );
    }
  }

  Future<bool> _sendMedia(File file, String type, {int seconds = 0}) async {
    if (_sending || !_canSend) return false;
    HapticFeedback.lightImpact();
    setState(() => _sending = true);
    EncryptedMediaPayload? payload;
    try {
      payload = await _mediaEncryption.encryptFile(
        source: file,
        currentUserId: widget.currentUserId,
        isGroup: _isGroup,
        peerId: _peerId,
        conversationId: _conversationId,
        mediaType: type,
      );
      final attachmentId = await _network.uploadMedia(
        payload.file,
        _conversationId,
        type,
      );
      final message = SvyazMessage(
        id: '${widget.currentUserId}_${DateTime.now().microsecondsSinceEpoch}',
        conversationId: _conversationId,
        senderId: '${widget.currentUserId}',
        recipientId: _recipientId,
        body: payload.manifest,
        createdAt: DateTime.now(),
        status: MessageStatus.pending,
        transport: MessageTransport.local,
        encrypted: true,
        attachmentId: attachmentId,
        messageType: type,
      );
      await _db.saveMessage(message);
      await _db.queue(message.id);
      await _load(remote: false);
      await _flushOutbox();
      await _load();
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось отправить: $e')),
        );
      }
      return false;
    } finally {
      if (payload != null && await payload.file.exists()) {
        await payload.file.delete();
      }
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendSelectedImage() async {
    final file = _selectedImage;
    if (file == null || _sending) return;

    final sent = await _sendMedia(file, 'image');
    if (sent && mounted) {
      setState(() => _selectedImage = null);
    }
  }

  Future<void> _startVoiceRecording() async {
    if (_recording || _sending) return;

    try {
      if (!await _recorder.hasPermission()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Разрешите доступ к микрофону.')),
          );
        }
        return;
      }

      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}/svyaz_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';

      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 96000,
          sampleRate: 44100,
        ),
        path: path,
      );

      HapticFeedback.selectionClick();

      if (mounted) {
        setState(() {
          _recording = true;
          _recordStarted = DateTime.now();
          _voiceRecordingPath = path;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка записи: $e')),
        );
      }
    }
  }

  Future<void> _finishVoiceRecording() async {
    if (!_recording) return;

    try {
      final path = await _recorder.stop();
      final duration = _recordStarted == null
          ? 0
          : DateTime.now().difference(_recordStarted!).inSeconds;

      final filePath = path ?? _voiceRecordingPath;

      if (mounted) {
        setState(() {
          _recording = false;
          _recordStarted = null;
          _voiceRecordingPath = null;
        });
      }

      if (filePath != null && File(filePath).existsSync()) {
        await _sendMedia(File(filePath), 'voice', seconds: duration);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _recording = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка завершения записи: $e')),
        );
      }
    }
  }

  Future<void> _toggleVoiceRecording() async {
    if (_recording) {
      await _finishVoiceRecording();
    } else {
      await _startVoiceRecording();
    }
  }

  // ---------------------------------------------------------------------------
  // Видеокружки в стиле Telegram: запись в оверлее поверх чата (без диалога)
  // ---------------------------------------------------------------------------

  void _pauseVoiceOnCircle() {
    if (_CirclePlayback.active.value == null) return;
    for (final p in _players.values) {
      p.pause();
    }
  }

  String? _nextCircleId(String id) {
    final i = _messages.indexWhere((m) => m.id == id);
    if (i < 0) return null;
    for (var j = i + 1; j < _messages.length; j++) {
      final x = _messages[j];
      if (x.messageType == 'circle' && x.deletedAt == null) return x.id;
    }
    return null;
  }

  Future<void> _loadCircleLens() async {
    try {
      final saved = await LocalDatabase.instance.getSetting('circle_camera');
      if (mounted && saved == 'back') setState(() => _circleFront = false);
    } catch (_) {}
  }

  void _setCircleLens(bool front) {
    if (mounted) setState(() => _circleFront = front);
    LocalDatabase.instance
        .setting('circle_camera', front ? 'front' : 'back')
        .catchError((_) {});
  }

  void _startCircleRecording() {
    if (_circleEntry != null) return;
    HapticFeedback.mediumImpact();
    _CirclePlayback.active.value = null;

    final handle = _CircleRecorderHandle(
      front: _circleFront,
      onLensChanged: _setCircleLens,
    );
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _CircleRecorder(
        handle: handle,
        onDone: (file, {String? error, bool tooShort = false}) {
          if (identical(_circleEntry, entry)) {
            _circleEntry = null;
            _circleHandle = null;
            entry.remove();
            entry.dispose();
          }
          if (!mounted) return;
          final messenger = ScaffoldMessenger.of(context);
          if (error != null) {
            messenger.showSnackBar(SnackBar(content: Text(error)));
          } else if (tooShort) {
            messenger.showSnackBar(
              const SnackBar(
                content: Text('Удерживайте кнопку, чтобы записать кружок'),
                duration: Duration(seconds: 2),
              ),
            );
          } else if (file != null) {
            _sendMedia(File(file.path), 'circle');
          }
        },
      ),
    );
    _circleEntry = entry;
    _circleHandle = handle;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  Future<File?> _mediaFile(SvyazMessage m) async {
    if (m.attachmentId == null || m.attachmentId!.isEmpty) return null;
    try {
      final ext = switch (m.messageType) {
        'voice' => 'm4a',
        'image' => 'jpg',
        _ => 'mp4',
      };
      final downloaded = await _network.downloadMedia(
        m.attachmentId!,
        m.encrypted ? 'bin' : ext,
      );
      if (!m.encrypted) return downloaded; // Legacy media remains readable.
      return await _mediaEncryption.decryptFile(
        message: m,
        encryptedFile: downloaded,
        extension: ext,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось расшифровать медиа: $e')),
        );
      }
      return null;
    }
  }

  Future<void> _playVoice(SvyazMessage m) async {
    _CirclePlayback.active.value = null;
    final player = _players.putIfAbsent(m.id, AudioPlayer.new);

    try {
      if (player.state == PlayerState.playing) {
        await player.pause();
        return;
      }

      if (player.state == PlayerState.paused) {
        await player.resume();
        return;
      }

      final file = await _mediaFile(m);
      if (file == null) return;

      await player.play(DeviceFileSource(file.path));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось воспроизвести аудио: $e')),
        );
      }
    }
  }

  String _formatAudioTime(Duration duration) {
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Future<void> _openImage(File file) async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.96),
      builder: (context) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 5,
                child: Center(
                  child: Image.file(file, fit: BoxFit.contain),
                ),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: SafeArea(
                child: IconButton.filled(
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white24,
                  ),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mediaBubble(SvyazMessage m) {
    if (m.messageType == 'image') {
      final fileFuture = _mediaFiles.putIfAbsent(m.id, () => _mediaFile(m));

      return FutureBuilder<File?>(
        future: fileFuture,
        builder: (context, snapshot) {
          final file = snapshot.data;

          if (snapshot.connectionState != ConnectionState.done ||
              file == null) {
            return Container(
              width: 230,
              height: 170,
              decoration: BoxDecoration(
                color: Pal.c(0xFF10080D),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Pal.c(0xFFA00045)),
              ),
              child: Center(
                child: CircularProgressIndicator(
                  color: Pal.c(0xFFE00065),
                  strokeWidth: 2,
                ),
              ),
            );
          }

          return GestureDetector(
            onTap: () => _openImage(file),
            child: Container(
              constraints: const BoxConstraints(
                maxWidth: 270,
                maxHeight: 340,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: Pal.c(0xFFA00045),
                  width: 1.2,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: Image.file(
                  file,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stack) => SizedBox(
                    width: 230,
                    height: 170,
                    child: Center(
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: Pal.fg(0.54),
                        size: 38,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    }

    if (m.messageType == 'voice') {
      final player = _players.putIfAbsent(m.id, AudioPlayer.new);
      final mine = m.senderId == '${widget.currentUserId}';

      return Container(
        constraints: const BoxConstraints(maxWidth: 270),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: mine ? Pal.mineFill : Pal.c(0xFF080608),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: mine ? Pal.mineEdge : Pal.c(0xFFA00045), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: Pal.c(0x55D0005B),
              blurRadius: 8,
              spreadRadius: 0.4,
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            StreamBuilder<PlayerState>(
              stream: player.onPlayerStateChanged,
              initialData: player.state,
              builder: (context, snapshot) {
                final isPlaying = snapshot.data == PlayerState.playing;

                return IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _playVoice(m),
                  icon: Icon(
                    isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: mine ? Colors.white : Pal.c(0xFFE00065),
                    size: 32,
                  ),
                );
              },
            ),
            Expanded(
              child: StreamBuilder<Duration>(
                stream: player.onDurationChanged,
                builder: (context, durationSnapshot) {
                  final duration = durationSnapshot.data ?? Duration.zero;

                  return StreamBuilder<Duration>(
                    stream: player.onPositionChanged,
                    builder: (context, positionSnapshot) {
                      final position = positionSnapshot.data ?? Duration.zero;
                      final totalMs = duration.inMilliseconds;
                      final positionMs = position.inMilliseconds;
                      final progress = totalMs > 0
                          ? (positionMs / totalMs).clamp(0.0, 1.0)
                          : 0.0;

                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LinearProgressIndicator(
                            value: totalMs > 0 ? progress : null,
                            minHeight: 3,
                            backgroundColor: mine ? Colors.white24 : Pal.c(0xFF4A1830),
                            valueColor: AlwaysStoppedAnimation<Color>(
                              mine ? Colors.white : Pal.c(0xFFD0005B),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '${_formatAudioTime(position)} / ${_formatAudioTime(duration)}',
                            style: TextStyle(
 color: mine ? Colors.white70 : Pal.c(0xFFBFAAB3),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      );
    }

    if (m.messageType == 'circle') {
      return _CircleMessageBubble(
        key: ValueKey('circle-${m.id}'),
        messageId: m.id,
        fileFuture: _mediaFiles.putIfAbsent(m.id, () => _mediaFile(m)),
        nextCircleId: _nextCircleId,
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Text(m.body),
    );
  }

  void _onComposerChanged() {
    if (mounted) setState(() {});
  }

  // ---------------------------------------------------------------------------
  // Плашка ввода в стиле Telegram: «таблетка» с эмодзи слева, скрепкой справа
  // и круглой кнопкой микрофон / кружок / отправить.
  // ---------------------------------------------------------------------------

  bool get _hasComposerContent =>
      _input.text.trim().isNotEmpty || _selectedImage != null;

  Widget _composerIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
  }) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 42, minHeight: 40),
      splashRadius: 22,
      icon: Icon(icon, color: kComposerIcon, size: 26),
    );
  }

  Widget _composerRoundButton({required Widget child}) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: kComposerAccent,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Pal.c(0x66D0005B), blurRadius: 10)],
      ),
      alignment: Alignment.center,
      child: child,
    );
  }

  Widget _buildComposerActionButton() {
    if (_hasComposerContent || _sending) {
      return GestureDetector(
        key: const ValueKey('composer-send'),
        behavior: HitTestBehavior.opaque,
        onTap: _sending
            ? null
            : (_selectedImage != null ? _sendSelectedImage : _sendText),
        child: _composerRoundButton(
          child: _sending
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(
                  Icons.arrow_upward_rounded,
                  color: Colors.white,
                  size: 24,
                ),
        ),
      );
    }

    return AnimatedScale(
      key: const ValueKey('composer-record'),
      scale: _recording ? 1.35 : 1.0,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _circleMode = !_circleMode),
        onLongPressStart: (_) {
          _recordGestureCancelled = false;
          if (_circleMode) {
            _startCircleRecording();
          } else {
            _startVoiceRecording();
          }
        },
        onLongPressMoveUpdate: (details) {
          final offset = details.localOffsetFromOrigin;
          if (_circleMode) {
            _circleHandle?.onDrag(offset);
          } else if (offset.dx < -65) {
            _recordGestureCancelled = true;
          }
        },
        onLongPressEnd: (_) {
          if (_circleMode) {
            _circleHandle?.onRelease();
            return;
          }
          if (_recordGestureCancelled) {
            if (_recording) {
              final path = _voiceRecordingPath;
              _recorder.cancel();
              if (mounted) {
                setState(() {
                  _recording = false;
                  _recordStarted = null;
                  _voiceRecordingPath = null;
                });
              }
              if (path != null) {
                File(path).delete().catchError((_) => File(path));
              }
            }
            return;
          }
          if (_recording) {
            _finishVoiceRecording();
          }
        },
        child: _composerRoundButton(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 150),
            transitionBuilder: (child, animation) => ScaleTransition(
              scale: animation,
              child: FadeTransition(opacity: animation, child: child),
            ),
            child: Icon(
              _circleMode ? Icons.videocam_rounded : Icons.mic_rounded,
              key: ValueKey(_circleMode),
              color: Colors.white,
              size: 22,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildComposerBar() {
    final recording = _recording;

    final Widget middle = recording
        ? _VoiceRecordingBar(
            key: const ValueKey('composer-recording'),
            startedAt: _recordStarted,
          )
        : TextField(
            key: const ValueKey('composer-text'),
            focusNode: _inputFocus,
            controller: _input,
            maxLength: SvyazConfig.maxMessageLength,
            minLines: 1,
            maxLines: 5,
            cursorColor: kChatPink,
            style: TextStyle(
              fontSize: 17,
              height: 1.25,
              color: Pal.foreground,
            ),
            strutStyle: const StrutStyle(
              fontSize: 17,
              height: 1.25,
              forceStrutHeight: true,
            ),
            onSubmitted: (_) => _sendText(),
            decoration: InputDecoration(
              counterText: '',
              hintText: 'Сообщение',
              hintStyle: TextStyle(
                color: kComposerHint,
                fontSize: 17,
                height: 1.25,
              ),
              isDense: true,
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              errorBorder: InputBorder.none,
              focusedErrorBorder: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 10),
            ),
          );

    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (!recording)
          _composerIconButton(
            icon: Icons.emoji_emotions_outlined,
            tooltip: 'Эмодзи и стикеры',
            onTap: _sending
                ? null
                : () async {
                    final code = await _pickCustomEmoji();
                    if (code != null) _insertCustomEmoji(code);
                  },
          )
        else
          const SizedBox(width: 6),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 140),
            child: middle,
          ),
        ),
        if (!recording)
          _composerIconButton(
            icon: Icons.attach_file_rounded,
            tooltip: 'Вложения',
            onTap: _sending ? null : _showComposerActions,
          ),
        if (!recording && _circleMode && !_hasComposerContent && !_sending)
          _composerIconButton(
            icon: _circleFront
                ? Icons.camera_front_outlined
                : Icons.camera_rear_outlined,
            tooltip: _circleFront
                ? 'Фронтальная камера. Нажми, чтобы сменить'
                : 'Основная камера. Нажми, чтобы сменить',
            onTap: () => _setCircleLens(!_circleFront),
          ),
        const SizedBox(width: 2),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 160),
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: animation,
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: _buildComposerActionButton(),
        ),
      ],
    );

    // Стеклянная «таблетка»: чат просвечивает и прокручивается под ней.
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(25),
          boxShadow: [
            BoxShadow(color: Pal.c(0x33D0005B), blurRadius: 16),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(25),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: kComposerSurface,
                borderRadius: BorderRadius.circular(25),
                border: Border.all(
                  color: recording ? kChatPink : kComposerBorder,
                ),
              ),
              child: row,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showComposerActions() async {
    FocusScope.of(context).unfocus();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Pal.c(0xFF211820),
      showDragHandle: true,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(4, 4, 4, 14),
                child: Text('Вложения',
                    style: TextStyle(
                      color: Pal.foreground,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    )),
              ),
              GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.12,
                children: [
                  _composerAction(sheetContext, Icons.photo_library_outlined,
                      'Галерея', _pickImage),
                  _composerAction(sheetContext, Icons.camera_alt_outlined,
                      'Камера', _pickCameraPhoto),
                  _composerAction(
                      sheetContext, Icons.movie_outlined, 'Видео', _pickVideo),
                  _composerAction(sheetContext, Icons.attach_file_rounded,
                      'Файл', _pickFile),
                  _composerAction(sheetContext, Icons.location_on_outlined,
                      'Геопозиция', _openMapShare),
                  _composerAction(
                      sheetContext, Icons.map_outlined, 'Карты', _openMapShare),
                  _composerAction(sheetContext, Icons.calendar_month_outlined,
                      'Календарь', _openCalendar),
                  _composerAction(
                      sheetContext, Icons.emoji_emotions_outlined, 'Эмодзи',
                      () async {
                    final code = await _pickCustomEmoji();
                    if (code != null) _insertCustomEmoji(code);
                  }),
                  _composerAction(sheetContext, Icons.content_paste,
                      'Из буфера', _pasteImageFromClipboard),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _composerAction(BuildContext sheetContext, IconData icon, String label,
      Future<void> Function() action) {
    return Material(
      color: Pal.c(0xFF30232C),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _sending
            ? null
            : () {
                Navigator.pop(sheetContext);
                action();
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: Pal.c(0xFFD36A8D), size: 27),
              const SizedBox(height: 7),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Pal.fg(0.7), fontSize: 11)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickCameraPhoto() async {
    try {
      final picked = await _picker.pickImage(source: ImageSource.camera);
      if (picked != null && mounted) {
        setState(() => _selectedImage = File(picked.path));
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось открыть камеру: $e')),
        );
    }
  }

  Future<void> _pickVideo() async {
    try {
      final picked = await _picker.pickVideo(source: ImageSource.gallery);
      if (picked != null && mounted)
        await _sendMedia(File(picked.path), 'video');
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось выбрать видео: $e')),
        );
    }
  }

  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles();
      final path = result?.files.single.path;
      if (path != null && mounted) await _sendMedia(File(path), 'file');
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось выбрать файл: $e')),
        );
    }
  }

  Future<void> _openCalendar() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const CalendarScreen(),
    ));
  }

  @override
  void dispose() {
    _input.removeListener(_onComposerChanged);
    _inputFocus.removeListener(_onComposerChanged);
    _inputFocus.dispose();
    _mediaEncryption.clearCache();
    _encryption.clearCache();
    _refreshTimer?.cancel();
    _input.dispose();
    _scroll.dispose();
    _recorder.dispose();
    for (final p in _players.values) {
      p.dispose();
    }
    for (final v in _videos.values) {
      v.dispose();
    }
    _CirclePlayback.active.removeListener(_pauseVoiceOnCircle);
    final circleEntry = _circleEntry;
    _circleEntry = null;
    _circleHandle = null;
    if (circleEntry != null) {
      try {
        circleEntry.remove();
        circleEntry.dispose();
      } catch (_) {}
    }
    _network.disconnectRealtime();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = _localPeerName ??
        widget.conversation['peerDisplayName']?.toString() ??
        widget.conversation['peerUsername']?.toString() ??
        widget.conversation['title']?.toString() ??
        'Личный чат';
    return Scaffold(
        appBar: AppBar(
          leading: _selectionMode
              ? IconButton(
                  tooltip: 'Отменить выбор',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _selectedMessageIds.clear()),
                )
              : null,
          title: _selectionMode
              ? Text('Выбрано: ${_selectedMessageIds.length}')
              : InkWell(
                  onTap: _openPeerProfile,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title),
                        Text(
                            _isGroup
                                ? 'Группа · ${widget.conversation['memberCount'] ?? 0} участников'
                                : 'Личные сообщения',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey)),
                      ])),
          actions: [
            if (_selectionMode) ...[
              IconButton(
                  tooltip: 'Копировать',
                  icon: const Icon(Icons.copy),
                  onPressed: _copySelectedMessages),
              IconButton(
                  tooltip: 'Удалить выбранные',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _deleteSelectedMessages),
            ] else ...[
              if (!_isGroup)
                IconButton(
                  tooltip: 'Голосовой звонок',
                  icon: const Icon(Icons.call_outlined),
                  onPressed: () => _startCall('audio'),
                ),
              if (!_isGroup)
                IconButton(
                  tooltip: 'Видеозвонок',
                  icon: const Icon(Icons.videocam_outlined),
                  onPressed: () => _startCall('video'),
                ),
              IconButton(
                tooltip: 'Оформление чата',
                icon: const Icon(Icons.wallpaper_outlined),
                onPressed: _showChatAppearanceMenu,
              ),
              IconButton(
                tooltip: 'Закреплённые сообщения',
                icon: const Icon(Icons.push_pin_outlined),
                onPressed: _showPinnedMessages,
              ),
              IconButton(
                tooltip: 'Медиа и файлы',
                icon: const Icon(Icons.photo_library_outlined),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) =>
                        MediaGalleryScreen(conversationId: _conversationId))),
              ),
              IconButton(
                tooltip: 'Проверка устройств и отпечатков',
                icon: const Icon(Icons.verified_user_outlined),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => DeviceVerificationScreen(
                      conversation: widget.conversation,
                      currentUserId: widget.currentUserId,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        body: Stack(children: [
          Positioned.fill(
            child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Pal.c(0xFF100B0F),
                  image: _chatWallpaperPath == null
                      ? null
                      : DecorationImage(
                          image: FileImage(File(_chatWallpaperPath!)),
                          fit: BoxFit.cover,
                          colorFilter: ColorFilter.mode(
                            Colors.black.withOpacity(0.42),
                            BlendMode.darken,
                          ),
                        ),
                ),
                child: _messages.isEmpty
                    ? const Center(child: Text('Напишите первое сообщение'))
                    : ListView.builder(
                        controller: _scroll,
                        padding: EdgeInsets.fromLTRB(
                          16,
                          12 + (_pinnedMessageId != null ? _pinnedBarHeight : 0),
                          16,
                          12 + _composerHeight,
                        ),
                        itemCount: _messages.length,
                        itemBuilder: (context, i) {
                          final m = _messages[i];
                          final mine = m.senderId == '${widget.currentUserId}';
                          final messageKey =
                              _messageKeys.putIfAbsent(m.id, GlobalKey.new);
                          return _AnimatedMessage(
                            key: ValueKey(m.id),
                            mine: mine,
                            child: GestureDetector(
                              onTapDown: (details) {
                                _messageTapPosition = details.globalPosition;
                              },
                              onLongPress: () {
                                if (_selectionMode) {
                                  _toggleMessageSelection(m);
                                } else {
                                  _toggleMessageSelection(m);
                                }
                              },
                              onTap: () {
                                if (_selectionMode) {
                                  _toggleMessageSelection(m);
                                } else {
                                  _messageActions(m, mine);
                                }
                              },
                              onHorizontalDragStart: (_) {
                                setState(() {
                                  _replyDragMessageId = m.id;
                                  _replyDragOffset = 0;
                                });
                              },
                              onHorizontalDragUpdate: (details) {
                                setState(() {
                                  _replyDragMessageId = m.id;
                                  _replyDragOffset =
                                      (_replyDragOffset + details.delta.dx)
                                          .clamp(-86.0, 0.0);
                                });
                              },
                              onHorizontalDragEnd: (_) {
                                final shouldReply =
                                    _replyDragMessageId == m.id &&
                                        _replyDragOffset < -42;
                                setState(() {
                                  _replyDragMessageId = null;
                                  _replyDragOffset = 0;
                                });
                                if (shouldReply) _replyToMessage(m);
                              },
                              onHorizontalDragCancel: () {
                                setState(() {
                                  _replyDragMessageId = null;
                                  _replyDragOffset = 0;
                                });
                              },
                              onDoubleTap: () {
                                if (m.serverId != null)
                                  _network
                                      .addReaction(m.serverId!, _quickReaction)
                                      .then((_) => _load())
                                      .catchError((_) {});
                              },
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  if (_replyDragMessageId == m.id &&
                                      _replyDragOffset < -12)
                                    Positioned(
                                      left: 5,
                                      top: 14,
                                      child: Icon(
                                        Icons.reply_rounded,
                                        color: Pal.c(0xFFD36A8D),
                                        size: 23,
                                      ),
                                    ),
                                  Transform.translate(
                                    offset: Offset(
                                      _replyDragMessageId == m.id
                                          ? _replyDragOffset
                                          : 0,
                                      0,
                                    ),
                                    child: Align(
                                      key: messageKey,
                                      alignment: mine
                                          ? Alignment.centerRight
                                          : Alignment.centerLeft,
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxWidth:
                                              MediaQuery.sizeOf(context).width *
                                                  0.78,
                                        ),
                                        child: IntrinsicWidth(
                                          child: Container(
                                            margin: const EdgeInsets.only(
                                                bottom: 8),
                                            padding: (m.messageType ==
                                                        'voice' ||
                                                    m.messageType == 'circle')
                                                ? EdgeInsets.zero
                                                : const EdgeInsets.all(10),
                                            constraints: const BoxConstraints(
                                                maxWidth: 520),
                                            decoration: (m.messageType ==
                                                        'voice' ||
                                                    m.messageType == 'circle')
                                                ? null
                                                : BoxDecoration(
                                                    color: mine ? Pal.mineFill : Pal.c(0xFF080608),
                                                    borderRadius:
                                                        BorderRadius.only(
                                                      topLeft:
                                                          const Radius.circular(
                                                              16),
                                                      topRight:
                                                          const Radius.circular(
                                                              16),
                                                      bottomLeft:
                                                          Radius.circular(
                                                              mine ? 16 : 5),
                                                      bottomRight:
                                                          Radius.circular(
                                                              mine ? 5 : 16),
                                                    ),
                                                    border: Border.all(
                                                      color: _highlightedMessageId ==
                                                              m.id
                                                          ? const Color(
                                                              0xFFFFD166)
                                                          : _selectedMessageIds
                                                                  .contains(
                                                                      m.id)
                                                              ? Pal.c(0xFFFFB5D0)
                                                              : (mine ? Pal.mineEdge : Pal.c(0xFFA00045)),
                                                      width: _highlightedMessageId ==
                                                              m.id
                                                          ? 3.0
                                                          : _selectedMessageIds
                                                                  .contains(
                                                                      m.id)
                                                              ? 2.4
                                                              : 1.2,
                                                    ),
                                                    boxShadow: [
                                                      BoxShadow(
                                                        color: Pal.c(0x66D0005B),
                                                        blurRadius: 9,
                                                        spreadRadius: 0.5,
                                                      ),
                                                    ],
                                                  ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.end,
                                              children: [
                                                if (m.replyTo != null)
                                                  Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                              bottom: 6),
                                                      child: Container(
                                                          width:
                                                              double.infinity,
                                                          padding:
                                                              const EdgeInsets.all(
                                                                  7),
                                                          decoration: BoxDecoration(
                                                              color: mine ? Colors.black26 : Pal.c(0xFF351322),
                                                              borderRadius:
                                                                  BorderRadius.circular(
                                                                      8)),
                                                          child: Text(_replyQuoteText(m),
                                                              maxLines: 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style: TextStyle(
 fontSize: 11,
 color: mine ? Colors.white70 : Pal.fg(0.7))))),
                                                m.deletedAt != null
                                                    ? Text(
                                                        'Сообщение удалено',
                                                        style: TextStyle(
                                                            color: mine ? Colors.white70 : Pal.fg(0.54),
                                                            fontStyle: FontStyle
                                                                .italic))
                                                    : (mine
 ? DefaultTextStyle.merge(
 style: const TextStyle(color: Colors.white),
 child: Pal.onAccentScope(() => _messageBody(m)),
 )
 : _messageBody(m)),
                                                if (m.editedAt != null)
 Align(
                                                      alignment:
                                                          Alignment.centerRight,
                                                      child: Text('изменено',
                                                          style: TextStyle(
                                                              fontSize: 9,
                                                              color: mine ? Colors.white60 : Pal.fg(0.38)))),
                                                if (m.reactions.isNotEmpty)
                                                  Wrap(
                                                      spacing: 4,
                                                      children: m.reactions
                                                          .map((r) => Chip(
                                                              label: _reactionContent(
                                                                  '${r['emoji']}'),
                                                              visualDensity:
                                                                  VisualDensity
                                                                      .compact,
                                                              backgroundColor:
 mine ? Colors.black26 : Pal.c(0xFF492033)))
                                                          .toList()),
                                                const SizedBox(height: 5),
                                                Text(
                                                  '${m.createdAt.hour.toString().padLeft(2, '0')}:${m.createdAt.minute.toString().padLeft(2, '0')} · ${m.status == MessageStatus.pending ? 'ожидает отправки' : m.status == MessageStatus.read ? 'прочитано ✓✓' : m.status == MessageStatus.delivered ? 'доставлено ✓✓' : 'отправлено ✓'}',
                                                  style: TextStyle(
 fontSize: 10,
 color: mine ? Colors.white70 : Pal.fg(0.54)),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        })),
          ),
          if (_pinnedMessageId != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _MeasureSize(
                onChange: (s) {
                  if (mounted && (s.height - _pinnedBarHeight).abs() > 0.5) {
                    setState(() => _pinnedBarHeight = s.height);
                  }
                },
                child: _buildPinnedBar(),
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _MeasureSize(
              onChange: (s) {
                if (mounted && (s.height - _composerHeight).abs() > 0.5) {
                  setState(() => _composerHeight = s.height);
                }
              },
              child: SafeArea(
              top: false,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (_replyToServerId != null) _buildReplyBar(),
                if (_selectedImage != null) _buildSelectedImageBar(),
                _buildComposerBar(),
              ])),
            ),
          ),
        ]));
  }
}

class _AnimatedMessage extends StatelessWidget {
  const _AnimatedMessage({
    super.key,
    required this.mine,
    required this.child,
  });

  final bool mine;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, value, child) {
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset((mine ? 12 : -12) * (1 - value), 0),
            child: Align(
              alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
              child: child,
            ),
          ),
        );
      },
    );
  }
}

// =============================================================================
// Видеокружки в стиле Telegram
// =============================================================================

String _fmtCircleTime(Duration d, {bool tenths = false}) {
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  if (!tenths) return '$m:$s';
  final t = (d.inMilliseconds.remainder(1000) ~/ 100).toString();
  return '$m:$s,$t';
}

/// Связывает жест на кнопке в композере с оверлеем записи.
/// Палец остаётся на кнопке, поэтому все движения приходят сюда.
class _CircleRecorderHandle {
  _CircleRecorderHandle({this.front = true, this.onLensChanged});

  _CircleRecorderState? _state;
  bool front;
  final ValueChanged<bool>? onLensChanged;
  bool cancelled = false;
  bool released = false;
  bool locked = false;
  final ValueNotifier<Offset> drag = ValueNotifier<Offset>(Offset.zero);

  void onDrag(Offset offset) {
    if (cancelled || released || locked) return;
    drag.value = offset;
    if (offset.dx < -90) {
      cancelled = true;
      HapticFeedback.mediumImpact();
      _state?._finish();
    } else if (offset.dy < -90) {
      locked = true;
      HapticFeedback.selectionClick();
      _state?._onLocked();
    }
  }

  void onRelease() {
    if (cancelled || released || locked) return;
    released = true;
    _state?._finish();
  }
}

enum _CirclePhase { starting, recording, preview }

class _CircleRecorder extends StatefulWidget {
  const _CircleRecorder({required this.handle, required this.onDone});

  final _CircleRecorderHandle handle;
  final void Function(XFile? file, {String? error, bool tooShort}) onDone;

  @override
  State<_CircleRecorder> createState() => _CircleRecorderState();
}

class _CircleRecorderState extends State<_CircleRecorder> {
  static const _maxDuration = Duration(seconds: 60);
  static const _minDuration = Duration(milliseconds: 900);

  CameraController? _camera;
  VideoPlayerController? _preview;
  XFile? _previewFile;
  final Stopwatch _stopwatch = Stopwatch();
  final ValueNotifier<Duration> _elapsed = ValueNotifier<Duration>(Duration.zero);
  Timer? _ticker;
  _CirclePhase _phase = _CirclePhase.starting;
  bool _busy = false;
  bool _completed = false;
  bool _glow = false;
  List<CameraDescription> _cameras = const [];
  bool _switching = false;
  String? _notice;
  Timer? _noticeTimer;

  void _showNotice(String text) {
    _noticeTimer?.cancel();
    if (!mounted) return;
    setState(() => _notice = text);
    _noticeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  /// Смена основной/фронтальной камеры. Если плагин не умеет менять камеру
  /// во время записи, говорим об этом: выбрать камеру можно кнопкой в плашке.
  Future<void> _flipCamera() async {
    final c = _camera;
    if (c == null ||
        !c.value.isInitialized ||
        _switching ||
        _busy ||
        _completed ||
        _phase == _CirclePhase.preview) {
      return;
    }
    final wantFront = !_h.front;
    final wanted =
        wantFront ? CameraLensDirection.front : CameraLensDirection.back;
    CameraDescription? target;
    final list = _cameras.isNotEmpty ? _cameras : await availableCameras();
    for (final d in list) {
      if (d.lensDirection == wanted) {
        target = d;
        break;
      }
    }
    if (target == null) {
      _showNotice(wantFront ? 'Фронтальной камеры нет' : 'Основной камеры нет');
      return;
    }
    if (mounted) setState(() => _switching = true);
    try {
      await c.setDescription(target);
      _h.front = wantFront;
      _h.onLensChanged?.call(wantFront);
    } catch (_) {
      _showNotice(
        'Во время записи камера не переключается. Выбери её до записи.',
      );
    }
    if (mounted) setState(() => _switching = false);
  }

  _CircleRecorderHandle get _h => widget.handle;

  @override
  void initState() {
    super.initState();
    _h._state = this;
    _init();
  }

  Future<void> _init() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw Exception('Камера не найдена');
      _cameras = cameras;
      final wanted =
          _h.front ? CameraLensDirection.front : CameraLensDirection.back;
      final description = cameras.firstWhere(
        (c) => c.lensDirection == wanted,
        orElse: () => cameras.first,
      );
      _h.front = description.lensDirection != CameraLensDirection.back;
      final controller = CameraController(
        description,
        ResolutionPreset.medium,
        enableAudio: true,
        videoBitrate: 900000,
        audioBitrate: 64000,
      );
      _camera = controller;
      await controller.initialize();
      if (!mounted || _completed) return;
      if (_h.cancelled) {
        _complete(null);
        return;
      }
      await controller.prepareForVideoRecording();
      await controller.startVideoRecording();
      if (!mounted || _completed) return;

      _stopwatch.start();
      _ticker = Timer.periodic(const Duration(milliseconds: 50), _onTick);
      HapticFeedback.mediumImpact();
      setState(() => _phase = _CirclePhase.recording);

      // Палец могли отпустить, пока камера ещё запускалась.
      if (_h.released || _h.cancelled) _finish();
    } catch (e) {
      _complete(null, error: 'Не удалось записать видеокружок: $e');
    }
  }

  void _onTick(Timer _) {
    _elapsed.value = _stopwatch.elapsed;
    if (_stopwatch.elapsed >= _maxDuration) _finish();
  }

  void _onLocked() {
    if (mounted) setState(() {});
  }

  Future<void> _deleteFile(XFile? f) async {
    if (f == null) return;
    try {
      await File(f.path).delete();
    } catch (_) {}
  }

  /// Остановка записи. Дальше: отмена / слишком коротко / превью (если запись
  /// закреплена) / сразу отправка (как в Telegram при отпускании пальца).
  Future<void> _finish() async {
    if (_phase != _CirclePhase.recording || _busy || _completed) return;
    _busy = true;
    _ticker?.cancel();
    _stopwatch.stop();
    final duration = _stopwatch.elapsed;
    _elapsed.value = duration;

    XFile? file;
    try {
      final c = _camera;
      if (c != null && c.value.isRecordingVideo) {
        file = await c.stopVideoRecording();
      }
    } catch (_) {}
    if (!mounted) return;

    if (_h.cancelled) {
      await _deleteFile(file);
      _complete(null);
      return;
    }
    if (file == null) {
      _complete(null, error: 'Не удалось сохранить запись');
      return;
    }
    if (duration < _minDuration) {
      await _deleteFile(file);
      _complete(null, tooShort: true);
      return;
    }
    if (_h.locked) {
      await _enterPreview(file);
      _busy = false;
      return;
    }
    _complete(file);
  }

  Future<void> _enterPreview(XFile file) async {
    try {
      final player = VideoPlayerController.file(
        File(file.path),
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      await player.initialize();
      await player.setLooping(false);
      if (!mounted) {
        await player.dispose();
        return;
      }
      final cam = _camera;
      _camera = null;
      _preview = player;
      _previewFile = file;
      setState(() => _phase = _CirclePhase.preview);
      await cam?.dispose();
    } catch (e) {
      await _deleteFile(file);
      _complete(null, error: 'Не удалось открыть превью: $e');
    }
  }

  Future<void> _complete(
    XFile? file, {
    String? error,
    bool tooShort = false,
  }) async {
    if (_completed) return;
    _completed = true;
    _ticker?.cancel();
    final cam = _camera;
    final prev = _preview;
    _camera = null;
    _preview = null;
    try {
      await prev?.dispose();
    } catch (_) {}
    try {
      await cam?.dispose();
    } catch (_) {}
    widget.onDone(file, error: error, tooShort: tooShort);
  }

  Future<void> _onTrash() async {
    if (_phase == _CirclePhase.recording) {
      _h.cancelled = true;
      await _finish();
    } else if (_phase == _CirclePhase.preview) {
      await _deleteFile(_previewFile);
      _complete(null);
    }
  }

  void _onMainButton() {
    if (_phase == _CirclePhase.recording) {
      _finish(); // закреплённая запись: стоп → превью
    } else if (_phase == _CirclePhase.preview) {
      _complete(_previewFile);
    }
  }

  Future<void> _togglePreview(VideoPlayerController p) async {
    if (p.value.isPlaying) {
      await p.pause();
    } else {
      if (p.value.position >= p.value.duration) {
        await p.seekTo(Duration.zero);
      }
      await p.play();
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _noticeTimer?.cancel();
    if (_h._state == this) _h._state = null;
    _elapsed.dispose();
    final cam = _camera;
    final prev = _preview;
    _camera = null;
    _preview = null;
    cam?.dispose();
    prev?.dispose();
    super.dispose();
  }

  Widget _roundButton({
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    double size = 58,
  }) {
    return Material(
      color: color,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, color: Colors.white, size: size * 0.46),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final size = (media.size.width * 0.74).clamp(220.0, 300.0).toDouble();
    final phase = _phase;
    final locked = _h.locked;
    final camera = _camera;
    final preview = _preview;

    // --- картинка внутри круга: всегда квадратная обрезка (cover) ---
    Widget video;
    if (phase == _CirclePhase.preview &&
        preview != null &&
        preview.value.isInitialized) {
      video = GestureDetector(
        onTap: () => _togglePreview(preview),
        child: Stack(
          fit: StackFit.expand,
          children: [
            FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: preview.value.size.width,
                height: preview.value.size.height,
                child: VideoPlayer(preview),
              ),
            ),
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: preview,
              builder: (_, v, __) => v.isPlaying
                  ? const SizedBox.shrink()
                  : const ColoredBox(
                      color: Colors.black26,
                      child: Center(
                        child: Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 64,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      );
    } else if (camera != null && camera.value.isInitialized) {
      final ar = camera.value.aspectRatio;
      final portrait = media.orientation == Orientation.portrait;
      final previewAspect = portrait ? 1 / ar : ar;
      video = FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: size,
          height: size / previewAspect,
          child: CameraPreview(camera),
        ),
      );
    } else {
      video = ColoredBox(
        color: Colors.black,
        child: Center(
          child: SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Pal.c(0xFFE00065),
            ),
          ),
        ),
      );
    }

    // --- кольцо прогресса вокруг круга ---
    Widget ring = const SizedBox.shrink();
    if (phase == _CirclePhase.recording) {
      ring = ValueListenableBuilder<Duration>(
        valueListenable: _elapsed,
        builder: (_, d, __) => CircularProgressIndicator(
          value: (d.inMilliseconds / _maxDuration.inMilliseconds)
              .clamp(0.0, 1.0)
              .toDouble(),
          strokeWidth: 4,
          strokeCap: StrokeCap.round,
          backgroundColor: Colors.white24,
          valueColor: AlwaysStoppedAnimation<Color>(Pal.c(0xFFFF315F)),
        ),
      );
    } else if (phase == _CirclePhase.preview && preview != null) {
      ring = ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: preview,
        builder: (_, v, __) {
          final total = v.duration.inMilliseconds;
          return CircularProgressIndicator(
            value: total > 0
                ? (v.position.inMilliseconds / total).clamp(0.0, 1.0).toDouble()
                : 0.0,
            strokeWidth: 4,
            strokeCap: StrokeCap.round,
            backgroundColor: Colors.white24,
            valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
          );
        },
      );
    }

    final circle = Stack(
      alignment: Alignment.center,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black,
            boxShadow: [
              BoxShadow(
                color: _glow
                    ? Colors.white.withOpacity(0.6)
                    : Pal.c(0x66D0005B),
                blurRadius: _glow ? 46 : 22,
                spreadRadius: _glow ? 10 : 1,
              ),
            ],
          ),
          child: ClipOval(child: video),
        ),
        IgnorePointer(
          child: SizedBox(width: size + 14, height: size + 14, child: ring),
        ),
      ],
    );

    // --- подсказка «закрепить» над кругом ---
    Widget lockHint = const SizedBox(height: 52);
    if (phase == _CirclePhase.recording && !locked) {
      lockHint = SizedBox(
        height: 52,
        child: ValueListenableBuilder<Offset>(
          valueListenable: _h.drag,
          builder: (_, o, __) {
            final t = (-o.dy / 90).clamp(0.0, 1.0).toDouble();
            return Opacity(
              opacity: 0.5 + 0.5 * t,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.lock_outline_rounded,
                    color: Color.lerp(Colors.white70, Colors.white, t),
                    size: 22,
                  ),
                  const Icon(
                    Icons.keyboard_arrow_up_rounded,
                    color: Colors.white54,
                    size: 20,
                  ),
                ],
              ),
            );
          },
        ),
      );
    }

    // --- нижняя зона: подсказка отмены / кнопки ---
    Widget bottom = const SizedBox(height: 74);
    if (phase == _CirclePhase.recording && !locked) {
      bottom = SizedBox(
        height: 74,
        child: Center(
          child: ValueListenableBuilder<Offset>(
            valueListenable: _h.drag,
            builder: (_, o, __) {
              final t = (-o.dx / 90).clamp(0.0, 1.0).toDouble();
              return Opacity(
                opacity: 1 - 0.6 * t,
                child: Transform.translate(
                  offset: Offset(o.dx.clamp(-90.0, 0.0).toDouble() * 0.5, 0),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.chevron_left_rounded,
                        color: Color.lerp(Colors.white70, Colors.redAccent, t),
                      ),
                      const Text(
                        'Влево — отмена',
                        style: TextStyle(color: Colors.white70, fontSize: 14),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
    } else if (phase == _CirclePhase.recording && locked) {
      bottom = SizedBox(
        height: 74,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _roundButton(
              icon: Icons.delete_outline_rounded,
              color: const Color(0xFF3A2A31),
              onTap: _onTrash,
            ),
            const SizedBox(width: 40),
            _roundButton(
              icon: Icons.stop_rounded,
              color: Pal.c(0xFFFF315F),
              onTap: _onMainButton,
            ),
          ],
        ),
      );
    } else if (phase == _CirclePhase.preview) {
      bottom = SizedBox(
        height: 74,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _roundButton(
              icon: Icons.delete_outline_rounded,
              color: const Color(0xFF3A2A31),
              onTap: _onTrash,
            ),
            const SizedBox(width: 40),
            _roundButton(
              icon: Icons.send_rounded,
              color: Pal.c(0xFFD0005B),
              onTap: _onMainButton,
            ),
          ],
        ),
      );
    }

    final timer = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (phase == _CirclePhase.recording) ...[
          const Icon(Icons.fiber_manual_record, color: Colors.red, size: 12),
          const SizedBox(width: 6),
        ],
        ValueListenableBuilder<Duration>(
          valueListenable: _elapsed,
          builder: (_, d, __) => Text(
            _fmtCircleTime(d, tenths: phase != _CirclePhase.preview),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );

    return Positioned.fill(
      child: Material(
        color: Colors.black.withOpacity(0.8),
        child: SafeArea(
          child: Stack(
            children: [
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    lockHint,
                    circle,
                    const SizedBox(height: 18),
                    timer,
                    SizedBox(
                      height: 28,
                      child: _notice == null
                          ? null
                          : Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                              ),
                              child: Center(
                                child: Text(
                                  _notice!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(height: 4),
                    bottom,
                  ],
                ),
              ),
              if (phase != _CirclePhase.preview)
                Positioned(
                  top: 8,
                  left: 8,
                  child: IconButton(
                    tooltip: 'Сменить камеру',
                    onPressed: _flipCamera,
                    icon: const Icon(
                      Icons.flip_camera_android_rounded,
                      color: Colors.white70,
                    ),
                  ),
                ),
              if (phase != _CirclePhase.preview)
                Positioned(
                  top: 8,
                  right: 8,
                  child: IconButton(
                    tooltip: 'Подсветка экрана',
                    onPressed: () => setState(() => _glow = !_glow),
                    icon: Icon(
                      _glow
                          ? Icons.flashlight_on_rounded
                          : Icons.flashlight_off_rounded,
                      color:
                          _glow ? const Color(0xFFFFD6E5) : Colors.white70,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Какой кружок сейчас играет со звуком (максимум один).
class _CirclePlayback {
  static final ValueNotifier<String?> active = ValueNotifier<String?>(null);
  static final Set<String> mounted = <String>{};
}

/// Кружок в ленте: без звука зациклен, тап — со звуком с начала,
/// после окончания автоматически включается следующий кружок.
class _CircleMessageBubble extends StatefulWidget {
  const _CircleMessageBubble({
    super.key,
    required this.messageId,
    required this.fileFuture,
    required this.nextCircleId,
  });

  final String messageId;
  final Future<File?> fileFuture;
  final String? Function(String id) nextCircleId;

  @override
  State<_CircleMessageBubble> createState() => _CircleMessageBubbleState();
}

class _CircleMessageBubbleState extends State<_CircleMessageBubble> {
  VideoPlayerController? _c;
  bool _failed = false;
  bool _soundMode = false;
  bool _completedHandled = false;

  String get _id => widget.messageId;

  @override
  void initState() {
    super.initState();
    _soundMode = _CirclePlayback.active.value == _id;
    _CirclePlayback.mounted.add(_id);
    _CirclePlayback.active.addListener(_onActiveChanged);
    _init();
  }

  Future<void> _init() async {
    try {
      final file = await widget.fileFuture;
      if (file == null) {
        if (mounted) setState(() => _failed = true);
        return;
      }
      final c = VideoPlayerController.file(
        file,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      _c = c;
      c.addListener(_onVideoTick);
      if (_soundMode) {
        await _startWithSound();
      } else {
        await _showAsPreview();
      }
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _showAsPreview() async {
    final c = _c;
    if (c == null) return;
    await c.setVolume(0);
    await c.setLooping(true);
    await c.seekTo(Duration.zero);
    await c.play();
  }

  Future<void> _startWithSound() async {
    final c = _c;
    if (c == null) return;
    _completedHandled = false;
    await c.setLooping(false);
    await c.setVolume(1);
    await c.seekTo(Duration.zero);
    await c.play();
  }

  void _onActiveChanged() {
    final want = _CirclePlayback.active.value == _id;
    if (want == _soundMode) return;
    _soundMode = want;
    if (_c != null) {
      if (want) {
        _startWithSound();
      } else {
        _showAsPreview();
      }
    }
    if (mounted) setState(() {});
  }

  void _onVideoTick() {
    final c = _c;
    if (c == null || !_soundMode || _completedHandled) return;
    final v = c.value;
    if (v.duration > Duration.zero && v.position >= v.duration && !v.isPlaying) {
      _completedHandled = true;
      final next = widget.nextCircleId(_id);
      if (next != null && _CirclePlayback.mounted.contains(next)) {
        _CirclePlayback.active.value = next;
      } else {
        _CirclePlayback.active.value = null;
      }
    }
  }

  Future<void> _onTap() async {
    final c = _c;
    if (c == null) return;
    if (!_soundMode) {
      _CirclePlayback.active.value = _id;
      return;
    }
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      if (c.value.position >= c.value.duration) {
        await c.seekTo(Duration.zero);
        _completedHandled = false;
      }
      await c.play();
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _CirclePlayback.mounted.remove(_id);
    _CirclePlayback.active.removeListener(_onActiveChanged);
    if (_CirclePlayback.active.value == _id) {
      final id = _id;
      Future.microtask(() {
        if (_CirclePlayback.active.value == id) {
          _CirclePlayback.active.value = null;
        }
      });
    }
    _c?.removeListener(_onVideoTick);
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = _soundMode;
    final side = active ? 270.0 : 154.0;
    final c = _c;

    Widget inner;
    if (_failed) {
      inner = Center(
        child: Icon(
          Icons.videocam_off_rounded,
          color: Pal.c(0xFFE00065),
          size: 40,
        ),
      );
    } else if (c == null || !c.value.isInitialized) {
      inner = Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Pal.c(0xFFE00065),
          ),
        ),
      );
    } else {
      inner = Stack(
        fit: StackFit.expand,
        children: [
          FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: c.value.size.width,
              height: c.value.size.height,
              child: VideoPlayer(c),
            ),
          ),
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: c,
            builder: (context, v, _) {
              final total = v.duration.inMilliseconds;
              final progress = total > 0
                  ? (v.position.inMilliseconds / total).clamp(0.0, 1.0).toDouble()
                  : 0.0;
              return Stack(
                fit: StackFit.expand,
                children: [
                  if (active && !v.isPlaying)
                    const ColoredBox(
                      color: Colors.black26,
                      child: Center(
                        child: Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 62,
                          shadows: [
                            Shadow(color: Colors.black87, blurRadius: 12),
                          ],
                        ),
                      ),
                    ),
                  if (active)
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: CircularProgressIndicator(
                          value: progress,
                          strokeWidth: 3,
                          strokeCap: StrokeCap.round,
                          backgroundColor: Colors.white24,
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Colors.white,
                          ),
                        ),
                      ),
                    ),
                  if (!active)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 12,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.volume_off_rounded,
                                color: Colors.white,
                                size: 12,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                _fmtCircleTime(v.duration),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (active)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 18,
                      child: Center(
                        child: Text(
                          '${_fmtCircleTime(v.position)} / ${_fmtCircleTime(v.duration)}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            decoration: TextDecoration.none,
                            shadows: [
                              Shadow(color: Colors.black87, blurRadius: 6),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (active)
                    Positioned(
                      top: 12,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Material(
                          color: Colors.black54,
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => _CirclePlayback.active.value = null,
                            child: const Padding(
                              padding: EdgeInsets.all(6),
                              child: Icon(
                                Icons.close_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      );
    }

    return GestureDetector(
      onTap: _onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeInOut,
        width: side,
        height: side,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Pal.c(0xFF080608),
          border: Border.all(color: Pal.c(0xFFA00045), width: 1.5),
          boxShadow: [
            BoxShadow(
              color: Pal.c(0x77D0005B),
              blurRadius: 12,
              spreadRadius: 0.5,
            ),
          ],
        ),
        child: ClipOval(child: inner),
      ),
    );
  }
}

// =============================================================================
// Плашка ввода в стиле Telegram
// =============================================================================

Color get kComposerSurface => Pal.c(0xE61A0D13);
Color get kComposerAccent => Pal.c(0xFFB50945);
Color get kComposerIcon => Pal.c(0xFFD7B4C3);
Color get kComposerHint => Pal.c(0xFF9C8791);
Color get kComposerBorder => Pal.c(0x66D0005B);
Color get kChatPink => Pal.c(0xFFFF4D7E);

/// Полоса записи голосового внутри плашки: мигающая точка, таймер, подсказка.
class _VoiceRecordingBar extends StatefulWidget {
  const _VoiceRecordingBar({super.key, required this.startedAt});

  final DateTime? startedAt;

  @override
  State<_VoiceRecordingBar> createState() => _VoiceRecordingBarState();
}

class _VoiceRecordingBarState extends State<_VoiceRecordingBar> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final started = widget.startedAt;
    final elapsed =
        started == null ? Duration.zero : DateTime.now().difference(started);
    final blinkOn = (elapsed.inMilliseconds ~/ 500).isEven;
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          const SizedBox(width: 6),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 200),
            opacity: blinkOn ? 1 : 0.25,
            child: const Icon(
              Icons.fiber_manual_record,
              color: Colors.red,
              size: 12,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _fmtCircleTime(elapsed, tenths: true),
            style: TextStyle(
              color: Pal.foreground,
              fontSize: 17,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const Spacer(),
          Icon(Icons.chevron_left_rounded, color: kComposerHint),
          Text(
            'Влево — отмена',
            style: TextStyle(color: kComposerHint, fontSize: 14),
          ),
          const SizedBox(width: 6),
        ],
      ),
    );
  }
}

// =============================================================================
// Превью сообщений (закрепы, ответы) и измерение размера плашек
// =============================================================================

class _PreviewInfo {
  const _PreviewInfo(this.icon, this.label, [this.caption]);

  final IconData icon;
  final String label;
  final String? caption;

  String get text {
    final c = caption;
    return (c != null && c.isNotEmpty) ? c : label;
  }
}

/// Человекочитаемое превью. Для медиа тело сообщения это зашифрованный
/// конверт (JSON), его показывать нельзя: берём подпись типа или реальный текст.
_PreviewInfo _previewInfoOf(SvyazMessage m) {
  final body = m.body.trim();
  final isEnvelope = body.startsWith('{') && body.contains('"format"');
  final caption = (body.isEmpty || isEnvelope) ? null : body;
  switch (m.messageType) {
    case 'image':
      return _PreviewInfo(Icons.photo_outlined, 'Фото', caption);
    case 'video':
      return _PreviewInfo(Icons.videocam_outlined, 'Видео', caption);
    case 'circle':
      return const _PreviewInfo(Icons.motion_photos_on_outlined, 'Видеосообщение');
    case 'voice':
      return const _PreviewInfo(Icons.mic_none_rounded, 'Голосовое сообщение');
    case 'location':
      return const _PreviewInfo(Icons.location_on_outlined, 'Геопозиция');
    default:
      if (m.messageType != 'text' || isEnvelope) {
        return _PreviewInfo(Icons.attach_file_rounded, 'Вложение', caption);
      }
      final text = body.replaceAll(RegExp(r'svyaz_emoji:s[1-5]_\d{2}'), '🙂');
      return _PreviewInfo(
        Icons.chat_bubble_outline_rounded,
        text.isEmpty ? 'Сообщение' : text,
      );
  }
}

/// Сообщает родителю размер ребёнка после layout (для отступов списка).
class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({required this.onChange, required Widget child})
      : super(child: child);

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _MeasureSizeRender(onChange);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _MeasureSizeRender renderObject,
  ) {
    renderObject.onChange = onChange;
  }
}

class _MeasureSizeRender extends RenderProxyBox {
  _MeasureSizeRender(this.onChange);

  ValueChanged<Size> onChange;
  Size? _old;

  @override
  void performLayout() {
    super.performLayout();
    final newSize = child?.size;
    if (newSize == null || _old == newSize) return;
    _old = newSize;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onChange(newSize);
    });
  }
}

// =============================================================================
// Кастомные эмодзи прямо в поле ввода
// =============================================================================

/// В поле каждое эмодзи хранится одним служебным символом (U+E000…),
/// поэтому курсор и выделение работают как с обычной буквой, а рисуется
/// на этом месте картинка. При отправке символ превращается в
/// `svyaz_emoji:код`, как и раньше.
class _EmojiTextController extends TextEditingController {
  static const int _base = 0xE000;
  static final RegExp _codeRe = RegExp(r'^s([1-5])_(\d{2})$');

  static String charFor(String code) {
    final m = _codeRe.firstMatch(code);
    if (m == null) return '';
    final index = (int.parse(m.group(1)!) - 1) * 100 + int.parse(m.group(2)!);
    return String.fromCharCode(_base + index);
  }

  static String? codeFor(int unit) {
    final index = unit - _base;
    if (index < 0 || index >= 500) return null;
    final code = 's${index ~/ 100 + 1}_${(index % 100).toString().padLeft(2, '0')}';
    return isSvyazEmoji(code) ? code : null;
  }

  /// Текст в том виде, в каком он уходит собеседнику.
  String get wireText {
    final b = StringBuffer();
    for (final u in text.codeUnits) {
      final code = codeFor(u);
      if (code != null) {
        b.write('svyaz_emoji:$code');
      } else {
        b.writeCharCode(u);
      }
    }
    return b.toString();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final t = text;
    var hasEmoji = false;
    for (final u in t.codeUnits) {
      if (codeFor(u) != null) {
        hasEmoji = true;
        break;
      }
    }
    if (!hasEmoji) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final children = <InlineSpan>[];
    final buf = StringBuffer();
    void flush() {
      if (buf.isNotEmpty) {
        children.add(TextSpan(text: buf.toString()));
        buf.clear();
      }
    }

    for (final u in t.codeUnits) {
      final code = codeFor(u);
      if (code == null) {
        buf.writeCharCode(u);
        continue;
      }
      flush();
      children.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Image.asset(svyazEmojiAsset(code), width: 22, height: 22),
        ),
      );
    }
    flush();
    return TextSpan(style: style, children: children);
  }
}
