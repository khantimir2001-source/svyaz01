import 'dart:async';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';
import '../core/config.dart';
import '../models/message.dart';
import '../network/network_service.dart';
import '../storage/local_database.dart';
import '../security/chat_encryption.dart';
import '../security/media_encryption.dart';
import 'device_verification_screen.dart';
import 'media_gallery_screen.dart';
import 'user_profile_screen.dart';
import 'group_profile_screen.dart';
import '../widgets/emoji_picker.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen(
      {super.key, required this.conversation, required this.currentUserId});
  final Map<String, dynamic> conversation;
  final int currentUserId;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _db = LocalDatabase.instance;
  final _network = NetworkService.instance;
  final _encryption = ChatEncryption();
  final _mediaEncryption = MediaEncryption();
  final _recorder = AudioRecorder();
  final _picker = ImagePicker();
  final Map<String, AudioPlayer> _players = {};
  final Map<String, VideoPlayerController> _videos = {};
  List<SvyazMessage> _messages = [];
  bool _sending = false, _recording = false;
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
    _load();
    _loadLocalPeerName();
    _loadEmojiPreferences();
    _network.connectRealtime(
      (message) async {
        if (!mounted || message.conversationId != _conversationId) return;
        await _db.saveMessage(message);
        if (message.senderId != '${widget.currentUserId}' && message.serverId != null) {
          try { await _network.acknowledgeMessage(message.serverId!, read: true); } catch (_) {}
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
        for (final m in remoteMessages) {
          await _db.saveMessage(m);
          if (m.senderId != '${widget.currentUserId}' && m.serverId != null) {
            try { await _network.acknowledgeMessage(m.serverId!, read: true); } catch (_) {}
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
    if (mounted && name != null && name.isNotEmpty) setState(() => _localPeerName = name);
  }

  Future<void> _loadEmojiPreferences() async {
    final favorites = await _db.getSetting('emoji_favorites');
    final quick = await _db.getSetting('quick_reaction');
    if (!mounted) return;
    setState(() {
      _emojiFavorites = (favorites ?? '')
          .split(',')
          .where(isSvyazEmoji)
          .toSet();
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
    final start = selection.isValid ? selection.start.clamp(0, value.text.length).toInt() : value.text.length;
    final end = selection.isValid ? selection.end.clamp(0, value.text.length).toInt() : value.text.length;
    final marker = 'svyaz_emoji:$code';
    final text = value.text.replaceRange(start, end, marker);
    final cursor = start + marker.length;
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: cursor),
    );
  }

  Widget _messageBody(SvyazMessage message) {
    final marker = RegExp(r'svyaz_emoji:(s[1-5]_\d{2})');
    final matches = marker.allMatches(message.body).toList();
    if (matches.isNotEmpty && message.messageType == 'text') {
      if (message.body.trim() == matches.single.group(0)) {
        final code = matches.single.group(1)!;
        return Image.asset(svyazEmojiAsset(code), width: 116, height: 116,
            fit: BoxFit.contain, errorBuilder: (_, __, ___) => Text(message.body));
      }
      final spans = <InlineSpan>[];
      var offset = 0;
      for (final match in matches) {
        if (match.start > offset) spans.add(TextSpan(text: message.body.substring(offset, match.start)));
        final code = match.group(1)!;
        if (isSvyazEmoji(code)) {
          spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle,
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Image.asset(svyazEmojiAsset(code), width: 28, height: 28,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink()))));
        } else {
          spans.add(TextSpan(text: match.group(0)));
        }
        offset = match.end;
      }
      if (offset < message.body.length) spans.add(TextSpan(text: message.body.substring(offset)));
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
    final action = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: const Color(0xFF211820),
        builder: (ctx) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                  leading: const Icon(Icons.reply),
                  title: const Text('Ответить'),
                  onTap: () => Navigator.pop(ctx, 'reply')),
              ListTile(
                  leading: const Icon(Icons.copy),
                  title: const Text('Копировать'),
                  onTap: () => Navigator.pop(ctx, 'copy')),
              ListTile(
                  leading: const Icon(Icons.forward_outlined),
                  title: const Text('Переслать'),
                  onTap: () => Navigator.pop(ctx, 'forward')),
              if (mine && m.serverId != null && m.messageType == 'text')
                ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('Редактировать'),
                    onTap: () => Navigator.pop(ctx, 'edit')),
              if (mine && m.serverId != null)
                ListTile(
                    leading: const Icon(Icons.delete_outline,
                        color: Colors.redAccent),
                    title: const Text('Удалить'),
                    onTap: () => Navigator.pop(ctx, 'delete')),
              ListTile(
                  leading: const Icon(Icons.add_reaction_outlined),
                  title: const Text('Поставить реакцию'),
                  onTap: () => Navigator.pop(ctx, 'react')),
            ])));
    if (!mounted || action == null) return;
    if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: m.body));
      return;
    }
    if (action == 'forward') {
      await _forwardMessage(m);
      return;
    }
    if (action == 'reply') {
      if (m.serverId == null) return;
      setState(() {
        _replyToServerId = m.serverId;
        _replyPreview = m.body;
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
    }
  }


  Future<void> _forwardMessage(SvyazMessage message) async {
    if (message.messageType != 'text') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Пока можно пересылать текстовые сообщения и стикеры.')),
      );
      return;
    }
    try {
      final chats = await _network.conversations();
      final destinations = chats.where((c) => '${c['id']}' != _conversationId).toList();
      if (!mounted) return;
      if (destinations.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Нет другого чата для пересылки.')),
        );
        return;
      }
      final target = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        backgroundColor: const Color(0xFF211820),
        builder: (ctx) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Переслать в…', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ),
              ...destinations.map((c) => ListTile(
                leading: CircleAvatar(
                  backgroundColor: const Color(0xFF451326),
                  child: Icon(c['isGroup'] == true ? Icons.groups : Icons.person),
                ),
                title: Text('${c['title'] ?? c['peerUsername'] ?? 'Чат'}'),
                subtitle: Text(c['isGroup'] == true ? 'Группа' : 'Личный чат'),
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
      final encrypted = await _encryption.encryptText(
        text: message.body,
        currentUserId: widget.currentUserId,
        isGroup: group,
        peerId: peerId,
        conversationId: targetId,
      );
      final outgoing = SvyazMessage(
        id: '${widget.currentUserId}_${DateTime.now().microsecondsSinceEpoch}',
        conversationId: targetId,
        senderId: '${widget.currentUserId}',
        recipientId: group ? 'group' : '$peerId',
        body: encrypted,
        createdAt: DateTime.now(),
        status: MessageStatus.pending,
        transport: MessageTransport.local,
        encrypted: true,
      );
      await _db.saveMessage(outgoing);
      await _db.queue(outgoing.id);
      await _flushOutbox();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Сообщение переслано.')),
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
    const choices = ['❤️', '😂', '👍', '👎', '🔥', '🥰', '😮', '😢', '🤡', '💀'];
    final value = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF211820),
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
                label: const Text('Эмодзи связЬ'),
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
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
        builder: (_) => ChatScreen(conversation: conversation, currentUserId: widget.currentUserId),
      ));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Не удалось открыть личный чат: $e')));
    }
  }

  Future<void> _sendText() async {
    final body = _input.text.trim();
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

  Future<void> _sendMedia(File file, String type, {int seconds = 0}) async {
    if (_sending || !_canSend) return;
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
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось отправить: $e')),
        );
      }
    } finally {
      if (payload != null && await payload.file.exists()) {
        await payload.file.delete();
      }
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleVoiceRecording() async {
    if (_recording) {
      final path = await _recorder.stop();
      final duration = _recordStarted == null
          ? 0
          : DateTime.now().difference(_recordStarted!).inSeconds;
      if (mounted) setState(() => _recording = false);
      if (path != null && File(path).existsSync())
        await _sendMedia(File(path), 'voice', seconds: duration);
      return;
    }
    try {
      if (!await _recorder.hasPermission()) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Разрешите доступ к микрофону.')));
        return;
      }
      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}/svyaz_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(
          const RecordConfig(
              encoder: AudioEncoder.aacLc, bitRate: 96000, sampleRate: 44100),
          path: path);
      HapticFeedback.selectionClick();
      if (mounted)
        setState(() {
          _recording = true;
          _recordStarted = DateTime.now();
        });
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ошибка записи: $e')));
    }
  }

  Future<void> _recordCircle() async {
    try {
      final XFile? video = await _picker.pickVideo(
          source: ImageSource.camera, maxDuration: const Duration(seconds: 60));
      if (video != null) await _sendMedia(File(video.path), 'circle');
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Не удалось записать видео: $e')));
    }
  }

  Future<File?> _mediaFile(SvyazMessage m) async {
    if (m.attachmentId == null || m.attachmentId!.isEmpty) return null;
    try {
      final ext = m.messageType == 'voice' ? 'm4a' : 'mp4';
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
    try {
      final file = await _mediaFile(m);
      if (file == null) return;
      final player = _players.putIfAbsent(m.id, AudioPlayer.new);
      await player.play(DeviceFileSource(file.path));
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Ошибка воспроизведения: $e')));
    }
  }

  Future<void> _playCircle(SvyazMessage m) async {
    final file = await _mediaFile(m);
    if (file == null || !mounted) return;
    final controller = VideoPlayerController.file(file);
    try {
      await controller.initialize();
      controller.setLooping(false);
      await controller.play();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      await showDialog<void>(
          context: context,
          builder: (ctx) => Dialog(
              backgroundColor: Colors.black,
              child: AspectRatio(
                  aspectRatio: controller.value.aspectRatio,
                  child: Stack(alignment: Alignment.center, children: [
                    VideoPlayer(controller),
                    IconButton(
                        onPressed: () => controller.value.isPlaying
                            ? controller.pause()
                            : controller.play(),
                        icon: Icon(
                            controller.value.isPlaying
                                ? Icons.pause_circle
                                : Icons.play_circle,
                            color: Colors.white,
                            size: 56))
                  ]))));
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось открыть видеокружок.')));
    } finally {
      await controller.dispose();
    }
  }

  Widget _mediaBubble(SvyazMessage m) {
    if (m.messageType == 'voice')
      return Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
            onPressed: () => _playVoice(m), icon: const Icon(Icons.play_arrow)),
        const Flexible(child: Text('Голосовое сообщение'))
      ]);
    if (m.messageType == 'circle')
      return GestureDetector(
          onTap: () => _playCircle(m),
          child: Container(
              width: 150,
              height: 150,
              decoration: const BoxDecoration(
                  shape: BoxShape.circle, color: Color(0xFF273D58)),
              child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.play_circle_fill, size: 54),
                    SizedBox(height: 4),
                    Text('Видеокружок')
                  ])));
    return Align(alignment: Alignment.centerLeft, child: Text(m.body));
  }

  @override
  void dispose() {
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
    _network.disconnectRealtime();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = _localPeerName ?? widget.conversation['peerDisplayName']?.toString() ??
        widget.conversation['peerUsername']?.toString() ??
        widget.conversation['title']?.toString() ?? 'Личный чат';
    return Scaffold(
        appBar: AppBar(
          title: InkWell(
              onTap: _openPeerProfile,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title),
                    Text(
                        _isGroup
                            ? 'Группа · ${widget.conversation['memberCount'] ?? 0} участников'
                            : 'Личные сообщения',
                        style:
                            const TextStyle(fontSize: 11, color: Colors.grey)),
                  ])),
          actions: [
            IconButton(
              tooltip: 'Медиа и файлы', icon: const Icon(Icons.photo_library_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MediaGalleryScreen(conversationId: _conversationId))),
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
        ),
        body: Column(children: [
          Expanded(
              child: _messages.isEmpty
                  ? const Center(child: Text('Напишите первое сообщение'))
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.all(16),
                      itemCount: _messages.length,
                      itemBuilder: (context, i) {
                        final m = _messages[i];
                        final mine = m.senderId == '${widget.currentUserId}';
                        return _AnimatedMessage(
                          key: ValueKey(m.id),
                          mine: mine,
                          child: GestureDetector(
                              onLongPress: () => _messageActions(m, mine),
                              onDoubleTap: () {
                                if (m.serverId != null)
                                  _network
                                      .addReaction(m.serverId!, _quickReaction)
                                      .then((_) => _load())
                                      .catchError((_) {});
                              },
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.all(10),
                                constraints:
                                    const BoxConstraints(maxWidth: 520),
                                decoration: BoxDecoration(
                                  color: mine
                                      ? const Color(0xFF263B59)
                                      : const Color(0xFF191F2A),
                                  borderRadius: BorderRadius.only(
                                    topLeft: const Radius.circular(16),
                                    topRight: const Radius.circular(16),
                                    bottomLeft: Radius.circular(mine ? 16 : 5),
                                    bottomRight: Radius.circular(mine ? 5 : 16),
                                  ),
                                  border: Border.all(
                                    color: mine
                                        ? const Color(0x334F78A8)
                                        : const Color(0x223D3D48),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    if (m.replyTo != null)
                                      Padding(
                                          padding:
                                              const EdgeInsets.only(bottom: 6),
                                          child: Container(
                                              width: double.infinity,
                                              padding: const EdgeInsets.all(7),
                                              decoration: BoxDecoration(
                                                  color:
                                                      const Color(0x223F718D),
                                                  borderRadius:
                                                      BorderRadius.circular(8)),
                                              child: Text(
                                                  'Ответ на сообщение · #${m.replyTo}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                      fontSize: 11,
                                                      color: Colors.white70)))),
                                    m.deletedAt != null
                                        ? const Text('Сообщение удалено',
                                            style: TextStyle(
                                                color: Colors.white54,
                                                fontStyle: FontStyle.italic))
                                        : _messageBody(m),
                                    if (m.editedAt != null)
                                      const Align(
                                          alignment: Alignment.centerRight,
                                          child: Text('изменено',
                                              style: TextStyle(
                                                  fontSize: 9,
                                                  color: Colors.white38))),
                                    if (m.reactions.isNotEmpty)
                                      Wrap(
                                          spacing: 4,
                                          children: m.reactions
                                              .map((r) => Chip(
                                                  label: _reactionContent('${r['emoji']}'),
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  backgroundColor:
                                                      const Color(0xFF492033)))
                                              .toList()),
                                    const SizedBox(height: 5),
                                    Text(
                                      '${m.createdAt.hour.toString().padLeft(2, '0')}:${m.createdAt.minute.toString().padLeft(2, '0')} · ${m.status == MessageStatus.pending ? 'ожидает отправки' : m.status == MessageStatus.read ? 'прочитано ✓✓' : m.status == MessageStatus.delivered ? 'доставлено ✓✓' : 'отправлено ✓'}',
                                      style: const TextStyle(
                                          fontSize: 10, color: Colors.white54),
                                    ),
                                  ],
                                ),
                              )),
                        );
                      })),
          SafeArea(
              top: false,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (_replyToServerId != null)
                  Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 7),
                      color: const Color(0xFF321522),
                      child: Row(children: [
                        const Icon(Icons.reply, size: 16),
                        const SizedBox(width: 7),
                        Expanded(
                            child: Text(_replyPreview ?? 'Ответ',
                                maxLines: 1, overflow: TextOverflow.ellipsis)),
                        IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: () => setState(() {
                                  _replyToServerId = null;
                                  _replyPreview = null;
                                }),
                            icon: const Icon(Icons.close, size: 18))
                      ])),
                AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                        color: _recording
                            ? const Color(0xFF321522)
                            : const Color(0x00000000),
                        border: Border(
                            top: BorderSide(
                                color: _recording
                                    ? const Color(0xFFB50945)
                                    : const Color(0x223D3D48)))),
                    child: Row(children: [
                      IconButton(
                          tooltip: 'Эмодзи и стикеры',
                          onPressed: _sending ? null : () async {
                            final code = await _pickCustomEmoji();
                            if (code != null) _insertCustomEmoji(code);
                          },
                          icon: const Icon(Icons.emoji_emotions_outlined)),
                      IconButton(
                          tooltip: 'Видеокружок',
                          onPressed: _sending ? null : _recordCircle,
                          icon: const Icon(Icons.videocam_outlined)),
                      IconButton(
                          tooltip: _recording
                              ? 'Остановить запись и отправить'
                              : 'Записать голосовое сообщение',
                          onPressed: _sending ? null : _toggleVoiceRecording,
                          icon: Icon(_recording ? Icons.stop_circle : Icons.mic,
                              color: _recording ? Colors.redAccent : null)),
                      Expanded(
                          child: TextField(
                              controller: _input,
                              maxLength: SvyazConfig.maxMessageLength,
                              minLines: 1,
                              maxLines: 5,
                              onSubmitted: (_) => _sendText(),
                              decoration: InputDecoration(
                                  counterText: '',
                                  hintText: _recording
                                      ? 'Идёт запись голосового…'
                                      : 'Сообщение...',
                                  border: const OutlineInputBorder(),
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10)))),
                      const SizedBox(width: 6),
                      IconButton.filled(
                          onPressed: _sending ? null : _sendText,
                          icon: const Icon(Icons.send))
                    ]))
              ])),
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
