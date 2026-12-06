import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http_parser/http_parser.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';
import '../core/config.dart';
import '../models/message.dart';

class NetworkService {
  NetworkService._();
  static final NetworkService instance = NetworkService._();

  String? token;
  WebSocketChannel? socket;
  StreamSubscription? _socketSubscription;
  final StreamController<Map<String, dynamic>> _callEvents =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _calendarEvents =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get calendarEventsStream =>
      _calendarEvents.stream;
  Stream<Map<String, dynamic>> get callEvents => _callEvents.stream;
  final List<Map<String, dynamic>> _recentCallEvents = [];
  List<Map<String, dynamic>> recentCallEvents(String callId) =>
      _recentCallEvents.where((event) {
        final nested = event['call'];
        final id = event['callId'] ?? (nested is Map ? nested['id'] : null);
        return '$id' == callId;
      }).toList();

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  Uri _uri(String path) => Uri.parse('${SvyazConfig.serverUrl}$path');

  Future<bool> health() async {
    try {
      final r =
          await http.get(_uri('/health')).timeout(const Duration(seconds: 5));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> _postAuth(
      String path, String username, String password,
      {String? phone}) async {
    final r = await http
        .post(_uri(path),
            headers: _headers,
            body: jsonEncode({
              'username': username,
              'password': password,
              if (phone != null && phone.isNotEmpty) 'phone': phone
            }))
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw Exception(
          data['error']?.toString() ?? 'Ошибка авторизации (${r.statusCode})');
    }
    token = data['token'] as String?;
    return Map<String, dynamic>.from(data['user'] as Map);
  }

  Future<Map<String, dynamic>> login(String username, String password) =>
      _postAuth('/auth/login', username, password);
  Future<Map<String, dynamic>> register(String username, String password,
          {String? phone}) =>
      _postAuth('/auth/register', username, password, phone: phone);

  Future<void> registerCryptoDevice({
    required String deviceId,
    required String encryptionPublicKey,
    required String signingPublicKey,
  }) async {
    final r = await http
        .post(_uri('/crypto/devices'),
            headers: _headers,
            body: jsonEncode({
              'deviceId': deviceId,
              'encryptionPublicKey': encryptionPublicKey,
              'signingPublicKey': signingPublicKey,
            }))
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw Exception(
          data['error'] ?? 'Не удалось зарегистрировать ключи устройства');
    }
  }

  Future<List<Map<String, dynamic>>> cryptoDevices(int userId) async {
    final r = await http
        .get(_uri('/crypto/users/$userId/devices'), headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось получить ключи устройств');
    return (data['devices'] as List? ?? [])
        .whereType<Map>()
        .map((x) => Map<String, dynamic>.from(x))
        .toList();
  }

  Future<List<Map<String, dynamic>>> calendarEvents(
      {required int from, required int to}) async {
    final uri = _uri('/calendar/events')
        .replace(queryParameters: {'from': '$from', 'to': '$to'});
    final r = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось синхронизировать календарь');
    return (data['events'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<Map<String, dynamic>> createCalendarEvent(
      Map<String, dynamic> event) async {
    final r = await http
        .post(_uri('/calendar/events'),
            headers: _headers, body: jsonEncode(event))
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 201)
      throw Exception(
          data['error'] ?? 'Не удалось сохранить событие на сервере');
    return Map<String, dynamic>.from(data['event'] as Map);
  }

  Future<Map<String, dynamic>> updateCalendarEvent(
      String id, Map<String, dynamic> event) async {
    final r = await http
        .put(_uri('/calendar/events/$id'),
            headers: _headers, body: jsonEncode(event))
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось обновить событие');
    return Map<String, dynamic>.from(data['event'] as Map);
  }

  Future<void> deleteCalendarEvent(String id) async {
    final r = await http
        .delete(_uri('/calendar/events/$id'), headers: _headers)
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200)
      throw Exception('Не удалось удалить событие (${r.statusCode})');
  }

  Future<List<Map<String, dynamic>>> calendarInvitations() async {
    final r = await http
        .get(_uri('/calendar/invitations'), headers: _headers)
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось получить приглашения');
    return (data['invitations'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> inviteCalendarUser(String eventId, int userId) async {
    final r = await http
        .post(_uri('/calendar/events/$eventId/invitations'),
            headers: _headers, body: jsonEncode({'userId': userId}))
        .timeout(const Duration(seconds: 10));
    if (r.statusCode != 201) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      throw Exception(data['error'] ?? 'Не удалось отправить приглашение');
    }
  }

  Future<void> respondCalendarInvitation(
      String eventId, String response) async {
    final r = await http
        .put(_uri('/calendar/events/$eventId/response'),
            headers: _headers, body: jsonEncode({'response': response}))
        .timeout(const Duration(seconds: 10));
    if (r.statusCode != 200) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      throw Exception(data['error'] ?? 'Не удалось ответить на приглашение');
    }
  }

  Future<Map<String, dynamic>> currentUser() async {
    final r = await http
        .get(_uri('/auth/me'), headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Сессия недействительна');
    return Map<String, dynamic>.from(data['user'] as Map);
  }

  Future<Map<String, dynamic>> userProfile(int userId) async {
    final r = await http
        .get(_uri('/users/$userId/profile'), headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось загрузить профиль');
    return Map<String, dynamic>.from(data['user'] as Map);
  }

  Future<Map<String, dynamic>> editMessage(
      String serverId, String encryptedBody) async {
    final r = await http
        .patch(_uri('/messages/$serverId'),
            headers: _headers, body: jsonEncode({'body': encryptedBody}))
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось изменить сообщение');
    return Map<String, dynamic>.from(data['message'] as Map);
  }

  Future<void> deleteMessage(String serverId) async {
    final r = await http
        .delete(_uri('/messages/$serverId'), headers: _headers)
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      throw Exception(data['error'] ?? 'Не удалось удалить сообщение');
    }
  }

  Future<List<Map<String, dynamic>>> addReaction(
      String serverId, String emoji) async {
    final r = await http
        .post(_uri('/messages/$serverId/reactions'),
            headers: _headers, body: jsonEncode({'emoji': emoji}))
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось добавить реакцию');
    return (data['reactions'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<List<Map<String, dynamic>>> removeReaction(
      String serverId, String emoji) async {
    final r = await http
        .delete(_uri('/messages/$serverId/reactions'),
            headers: _headers, body: jsonEncode({'emoji': emoji}))
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось убрать реакцию');
    return (data['reactions'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<List<Map<String, dynamic>>> fetchPinnedMessages(
      String conversationId) async {
    final r = await http
        .get(_uri('/conversations/$conversationId/pins'), headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200) {
      throw Exception(data['error'] ?? 'Не удалось получить список закрепов');
    }
    return (data['pins'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> addPinnedMessage(String conversationId, String messageId) async {
    final r = await http
        .post(_uri('/conversations/$conversationId/pins'),
            headers: _headers,
            body:
                jsonEncode({'messageId': int.tryParse(messageId) ?? messageId}))
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200) {
      throw Exception(data['error'] ?? 'Не удалось закрепить сообщение');
    }
  }

  Future<void> removePinnedMessage(
      String conversationId, String messageId) async {
    final r = await http
        .delete(_uri('/conversations/$conversationId/pins/$messageId'),
            headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200) {
      throw Exception(data['error'] ?? 'Не удалось открепить сообщение');
    }
  }

  Future<int?> fetchPinnedMessage(String conversationId) async {
    final r = await http
        .get(
          _uri('/conversations/$conversationId/pin'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200) {
      throw Exception(
          data['error'] ?? 'Не удалось получить закреплённое сообщение');
    }
    return int.tryParse('${data['messageId'] ?? ''}');
  }

  Future<void> pinMessage(String conversationId, String messageId) async {
    final r = await http
        .put(
          _uri('/conversations/$conversationId/pin'),
          headers: _headers,
          body: jsonEncode({'messageId': int.tryParse(messageId) ?? messageId}),
        )
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200) {
      throw Exception(data['error'] ?? 'Не удалось закрепить сообщение');
    }
  }

  Future<void> unpinMessage(String conversationId) async {
    final r = await http
        .delete(
          _uri('/conversations/$conversationId/pin'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200) {
      throw Exception(data['error'] ?? 'Не удалось открепить сообщение');
    }
  }

  Future<Map<String, dynamic>> updateProfile(
      {required String displayName,
      required String about,
      String? phone}) async {
    final r = await http
        .patch(_uri('/profile'),
            headers: _headers,
            body: jsonEncode(
                {'displayName': displayName, 'about': about, 'phone': phone}))
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось сохранить профиль');
    return Map<String, dynamic>.from(data['user'] as Map);
  }

  String authenticatedMediaUrl(String relativeUrl) =>
      _uri(relativeUrl).toString();

  Future<String> uploadAvatar(File file) async {
    if (token == null) throw Exception('Не выполнен вход');
    final request = http.MultipartRequest('POST', _uri('/profile/avatar'))
      ..headers['Authorization'] = 'Bearer $token'
      ..files.add(await http.MultipartFile.fromPath('file', file.path));
    final streamed = await request.send().timeout(const Duration(seconds: 45));
    final response = await http.Response.fromStream(streamed);
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось загрузить аватар');
    return data['avatarUrl'].toString();
  }

  Future<List<Map<String, dynamic>>> conversationMedia(
      String conversationId) async {
    final r = await http
        .get(
            _uri('/conversations/${Uri.encodeComponent(conversationId)}/media'),
            headers: _headers)
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось загрузить медиагалерею');
    return (data['media'] as List? ?? [])
        .whereType<Map>()
        .map((x) => Map<String, dynamic>.from(x))
        .toList();
  }

  Future<void> acknowledgeMessage(String serverId, {bool read = false}) async {
    final r = await http
        .post(_uri('/messages/$serverId/receipt'),
            headers: _headers,
            body: jsonEncode({'state': read ? 'read' : 'delivered'}))
        .timeout(const Duration(seconds: 10));
    if (r.statusCode != 200) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      throw Exception(data['error'] ?? 'Не удалось обновить статус');
    }
  }

  Future<void> registerPushDevice(
      {required String tokenValue,
      String platform = 'android',
      required String deviceId}) async {
    final r = await http
        .post(_uri('/push/register'),
            headers: _headers,
            body: jsonEncode({'token': tokenValue, 'platform': platform}))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200)
      throw Exception('Не удалось зарегистрировать push-токен');
  }

  Future<void> unregisterPushDevice(String tokenValue) async {
    final r = await http
        .delete(_uri('/push/register'),
            headers: _headers, body: jsonEncode({'token': tokenValue}))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw Exception('Не удалось удалить push-токен');
  }

  Future<List<Map<String, dynamic>>> callIceConfig() async {
    final r = await http
        .get(_uri('/calls/ice-config'), headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200) {
      throw Exception(data['error'] ?? 'Не удалось получить настройки ICE');
    }
    return (data['iceServers'] as List? ?? [])
        .whereType<Map>()
        .map((entry) => Map<String, dynamic>.from(entry))
        .toList();
  }

  Future<Map<String, dynamic>> startCall(String conversationId,
      {String kind = 'audio'}) async {
    final r = await http
        .post(_uri('/calls'),
            headers: _headers,
            body: jsonEncode(
                {'conversationId': conversationId, 'callType': kind}))
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 201)
      throw Exception(data['error'] ?? 'Не удалось начать звонок');
    return Map<String, dynamic>.from(data['call'] as Map);
  }

  Future<Map<String, dynamic>> answerCall(String callId) =>
      _callAction(callId, 'answer');
  Future<Map<String, dynamic>> declineCall(String callId) =>
      _callAction(callId, 'reject');
  Future<Map<String, dynamic>> endCall(String callId) =>
      _callAction(callId, 'end');

  Future<Map<String, dynamic>> _callAction(String callId, String action) async {
    final r = await http
        .patch(_uri('/calls/${Uri.encodeComponent(callId)}'),
            headers: _headers, body: jsonEncode({'action': action}))
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(
          data['error'] ?? 'Не удалось выполнить действие со звонком');
    return Map<String, dynamic>.from(data);
  }

  Future<List<Map<String, dynamic>>> callHistory() async {
    final r = await http
        .get(_uri('/calls'), headers: _headers)
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось получить историю звонков');
    return (data['calls'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  void sendCallSignal(
      String type, String callId, Map<String, dynamic> payload) {
    if (!['call_offer', 'call_answer_sdp', 'call_ice', 'call_media_state']
        .contains(type)) {
      throw ArgumentError.value(type, 'type', 'Unsupported call signal');
    }
    socket?.sink.add(jsonEncode({
      'type': 'call_signal',
      'callId': callId,
      'signal': {'type': type, 'payload': payload}
    }));
  }

  Future<bool> isUserMuted(int userId) async {
    final r = await http
        .get(_uri('/users/$userId/mute'), headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(
          data['error'] ?? 'Не удалось получить настройки уведомлений');
    return data['muted'] == true;
  }

  Future<bool> setUserMuted(int userId, bool muted) async {
    final uri = _uri('/users/$userId/mute');
    final r = muted
        ? await http
            .put(uri, headers: _headers)
            .timeout(const Duration(seconds: 10))
        : await http
            .delete(uri, headers: _headers)
            .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(
          data['error'] ?? 'Не удалось изменить настройки уведомлений');
    return data['muted'] == true;
  }

  Future<List<Map<String, dynamic>>> searchUsers(String query) async {
    final q = query.trim();
    if (q.length < 2) return [];
    final uri = _uri('/users/search').replace(queryParameters: {'q': q});
    final r = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200) throw Exception(data['error'] ?? 'Ошибка поиска');
    return (data['users'] as List? ?? [])
        .whereType<Map>()
        .map((x) => Map<String, dynamic>.from(x))
        .toList();
  }

  Future<List<Map<String, dynamic>>> conversations() async {
    final r = await http
        .get(_uri('/conversations'), headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось загрузить чаты');
    return (data['conversations'] as List? ?? [])
        .whereType<Map>()
        .map((x) => Map<String, dynamic>.from(x))
        .toList();
  }

  Future<Map<String, dynamic>> openDirectConversation(int userId) async {
    final r = await http
        .post(_uri('/conversations/direct/$userId'), headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode < 200 || r.statusCode >= 300)
      throw Exception(data['error'] ?? 'Не удалось создать чат');
    return Map<String, dynamic>.from(data['conversation'] as Map);
  }

  Future<Map<String, dynamic>> createGroup(
      String title, List<int> memberIds) async {
    final r = await http
        .post(_uri('/conversations/group'),
            headers: _headers,
            body: jsonEncode({'title': title, 'memberIds': memberIds}))
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode < 200 || r.statusCode >= 300)
      throw Exception(data['error'] ?? 'Не удалось создать группу');
    return Map<String, dynamic>.from(data['conversation'] as Map);
  }

  Future<Map<String, dynamic>> groupProfile(String conversationId) async {
    final r = await http
        .get(
            _uri(
                '/conversations/${Uri.encodeComponent(conversationId)}/profile'),
            headers: _headers)
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось загрузить профиль группы');
    return Map<String, dynamic>.from(data);
  }

  Future<void> updateGroupProfile(String conversationId,
      {required String title, required String description}) async {
    final r = await http
        .patch(
            _uri(
                '/conversations/${Uri.encodeComponent(conversationId)}/profile'),
            headers: _headers,
            body: jsonEncode({'title': title, 'description': description}))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      throw Exception(data['error'] ?? 'Не удалось изменить группу');
    }
  }

  Future<Map<String, dynamic>> updateGroupSettings(String conversationId,
      {required bool membersCanInvite,
      required bool membersCanEditInfo,
      bool? membersCanStartCalls}) async {
    final r = await http
        .patch(
            _uri(
                '/conversations/${Uri.encodeComponent(conversationId)}/settings'),
            headers: _headers,
            body: jsonEncode({
              'membersCanInvite': membersCanInvite,
              'membersCanEditInfo': membersCanEditInfo,
              if (membersCanStartCalls != null)
                'membersCanStartCalls': membersCanStartCalls
            }))
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось сохранить настройки группы');
    return Map<String, dynamic>.from(data['settings'] as Map);
  }

  Future<String> uploadGroupAvatar(String conversationId, File file) async {
    if (token == null) throw Exception('Не выполнен вход');
    final request = http.MultipartRequest('POST',
        _uri('/conversations/${Uri.encodeComponent(conversationId)}/avatar'))
      ..headers['Authorization'] = 'Bearer $token'
      ..files.add(await http.MultipartFile.fromPath('file', file.path,
          contentType: MediaType('application', 'octet-stream')));
    final streamed = await request.send().timeout(const Duration(seconds: 45));
    final response = await http.Response.fromStream(streamed);
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось изменить аватар группы');
    return data['avatarUrl'].toString();
  }

  Future<List<Map<String, dynamic>>> groupActions(String conversationId) async {
    final r = await http
        .get(
            _uri(
                '/conversations/${Uri.encodeComponent(conversationId)}/actions'),
            headers: _headers)
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось загрузить историю действий');
    return (data['actions'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> leaveGroup(String conversationId) async {
    final r = await http
        .delete(
            _uri(
                '/conversations/${Uri.encodeComponent(conversationId)}/members/me'),
            headers: _headers)
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      throw Exception(data['error'] ?? 'Не удалось покинуть группу');
    }
  }

  Future<List<Map<String, dynamic>>> groupMembers(String conversationId) async {
    final r = await http
        .get(
            _uri(
                '/conversations/${Uri.encodeComponent(conversationId)}/members'),
            headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось загрузить участников');
    return (data['members'] as List? ?? [])
        .whereType<Map>()
        .map((x) => Map<String, dynamic>.from(x))
        .toList();
  }

  Future<void> addGroupMember(String conversationId, int userId) async {
    final r = await http
        .post(
            _uri(
                '/conversations/${Uri.encodeComponent(conversationId)}/members'),
            headers: _headers,
            body: jsonEncode({'userId': userId}))
        .timeout(const Duration(seconds: 10));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      throw Exception(data['error'] ?? 'Не удалось добавить участника');
    }
  }

  Future<List<SvyazMessage>> fetchMessages(String conversationId) async {
    final uri = _uri('/messages/${Uri.encodeComponent(conversationId)}');
    final r = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200)
      throw Exception(data['error'] ?? 'Не удалось загрузить сообщения');
    return (data['messages'] as List? ?? [])
        .whereType<Map>()
        .map((x) => _fromServer(Map<String, dynamic>.from(x)))
        .toList();
  }

  Future<SvyazMessage> fetchMessage(
      String conversationId, String messageId) async {
    final uri = _uri(
      '/messages/${Uri.encodeComponent(conversationId)}/${Uri.encodeComponent(messageId)}',
    );
    final response = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200) {
      throw Exception(data['error'] ?? 'Не удалось загрузить сообщение');
    }
    final raw = data['message'];
    if (raw is! Map) throw Exception('Сервер вернул некорректное сообщение');
    return _fromServer(Map<String, dynamic>.from(raw));
  }

  Future<String> uploadMedia(
      File file, String conversationId, String mediaType) async {
    if (token == null) throw Exception('Не выполнен вход');
    final request = http.MultipartRequest('POST', _uri('/media/upload'))
      ..headers['Authorization'] = 'Bearer $token'
      ..fields['conversationId'] = conversationId
      ..fields['mediaType'] = mediaType
      ..files.add(await http.MultipartFile.fromPath('file', file.path,
          contentType: MediaType.parse('application/octet-stream')));
    final streamed = await request.send().timeout(const Duration(seconds: 60));
    final response = await http.Response.fromStream(streamed);
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300)
      throw Exception(data['error'] ?? 'Не удалось отправить медиа');
    return data['id'].toString();
  }

  Future<File> downloadMedia(String mediaId, String extension) async {
    if (token == null) throw Exception('Не выполнен вход');
    final r = await http
        .get(_uri('/media/${Uri.encodeComponent(mediaId)}'), headers: _headers)
        .timeout(const Duration(seconds: 60));
    if (r.statusCode != 200)
      throw Exception('Не удалось загрузить медиа (${r.statusCode})');
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/svyaz_$mediaId.$extension');
    await file.writeAsBytes(r.bodyBytes, flush: true);
    return file;
  }

  Future<SvyazMessage> sendMessage(SvyazMessage message) async {
    if (token == null) throw Exception('Не выполнен вход');
    final r = await http
        .post(_uri('/messages'),
            headers: _headers,
            body: jsonEncode({
              'clientId': message.id,
              'conversationId': message.conversationId,
              'body': message.body,
              'createdAt': message.createdAt.millisecondsSinceEpoch,
              'ttl': message.ttl,
              'hopCount': message.hopCount,
              'encrypted': message.encrypted,
              'attachmentId': message.attachmentId,
              'messageType': message.messageType,
              'replyTo': message.replyTo,
            }))
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode < 200 || r.statusCode >= 300)
      throw Exception(data['error'] ?? 'Сообщение не отправлено');
    return _fromServer(Map<String, dynamic>.from(data['message'] as Map));
  }

  SvyazMessage _fromServer(Map<String, dynamic> m) {
    final created = m['createdAt'] ?? m['created_at'];
    return SvyazMessage(
      id: (m['clientId'] ?? m['client_id'] ?? m['id']).toString(),
      serverId: (m['id'] == null) ? null : m['id'].toString(),
      conversationId: (m['conversationId'] ?? m['conversation_id']).toString(),
      senderId: (m['senderId'] ?? m['sender_id']).toString(),
      recipientId: (m['recipientId'] ?? m['recipient_id']).toString(),
      body: (m['body'] ?? '').toString(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(_int(created)),
      status: MessageStatus.values.firstWhere((x) => x.name == m['status'],
          orElse: () => MessageStatus.sent),
      transport: MessageTransport.internet,
      ttl: _int(m['ttl'] ?? 8),
      hopCount: _int(m['hopCount'] ?? m['hop_count'] ?? 0),
      encrypted: m['encrypted'] == true || m['encrypted'] == 1,
      attachmentId: m['attachmentId']?.toString(),
      messageType: (m['messageType'] ?? m['message_type'] ?? 'text').toString(),
      editedAt: m['editedAt'] == null ? null : _int(m['editedAt']),
      deletedAt: m['deletedAt'] == null ? null : _int(m['deletedAt']),
      replyTo: m['replyTo']?.toString() ?? m['reply_to']?.toString(),
      reactions: (m['reactions'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
    );
  }

  int _int(dynamic value) => value is int ? value : int.tryParse('$value') ?? 0;

  Future<void> connectRealtime(
    void Function(SvyazMessage) onMessage, {
    void Function(SvyazMessage)? onMessageUpdated,
    void Function(SvyazMessage)? onMessageDeleted,
    void Function(String messageId, List<Map<String, dynamic>> reactions)?
        onReactions,
    void Function(Map<String, dynamic> receipt)? onReceipt,
    void Function(Map<String, dynamic> callEvent)? onCallEvent,
    void Function()? onDisconnected,
  }) async {
    if (token == null || token!.isEmpty) return;
    await disconnectRealtime();
    final wsUrl = SvyazConfig.serverUrl.replaceFirst(RegExp('^http'), 'ws');
    try {
      socket = WebSocketChannel.connect(
          Uri.parse('$wsUrl/ws?token=${Uri.encodeQueryComponent(token!)}'));
      await socket!.ready.timeout(const Duration(seconds: 10));
      _socketSubscription = socket!.stream.listen((raw) {
        try {
          final data = jsonDecode(raw.toString()) as Map<String, dynamic>;
          final type = data['type'];
          if (data['message'] is Map) {
            final message =
                _fromServer(Map<String, dynamic>.from(data['message'] as Map));
            if (type == 'message') onMessage(message);
            if (type == 'message_updated') onMessageUpdated?.call(message);
            if (type == 'message_deleted') onMessageDeleted?.call(message);
          } else if (type == 'message_receipt') {
            onReceipt?.call(Map<String, dynamic>.from(data));
          } else if (type == 'message_reactions') {
            final reactions = (data['reactions'] as List? ?? [])
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
            onReactions?.call(data['messageId'].toString(), reactions);
          } else if (type == 'calendar_invitation' ||
              type == 'calendar_event_updated' ||
              type == 'calendar_event_deleted') {
            _calendarEvents.add(Map<String, dynamic>.from(data));
          } else if (type is String &&
              (type.startsWith('call_') || type == 'call_signal')) {
            final event = Map<String, dynamic>.from(data);
            _recentCallEvents.add(event);
            if (_recentCallEvents.length > 40) _recentCallEvents.removeAt(0);
            _callEvents.add(event);
            onCallEvent?.call(event);
          }
        } catch (_) {}
      }, onError: (_) {
        onDisconnected?.call();
      }, onDone: () {
        onDisconnected?.call();
      });
    } catch (_) {
      onDisconnected?.call();
    }
  }

  Future<void> disconnectRealtime() async {
    await _socketSubscription?.cancel();
    _socketSubscription = null;
    final old = socket;
    socket = null;
    try {
      await old?.sink.close();
    } catch (_) {}
  }
}
