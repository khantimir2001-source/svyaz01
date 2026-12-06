import 'dart:async';
import 'dart:convert';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../network/network_service.dart';

@pragma('vm:entry-point')
Future<void> svyazFirebaseBackgroundHandler(RemoteMessage message) async {
  DartPluginRegistrant.ensureInitialized();
  await Firebase.initializeApp();
  // Notification+data pushes are displayed by Android itself. For data-only
  // pushes, create a local high-priority notification so the call is not lost.
  final data = message.data;
  final isCall = data['kind'] == 'call' || data['type'] == 'incoming_call';
  if (!isCall) return;
  final callId = data['callId']?.toString() ?? data['id']?.toString() ?? '';
  if (callId.isEmpty) return;

  final plugin = FlutterLocalNotificationsPlugin();
  const init = InitializationSettings(
    android: AndroidInitializationSettings('@mipmap/ic_launcher'),
  );
  await plugin.initialize(init);
  final android = plugin.resolvePlatformSpecificImplementation<
      AndroidFlutterLocalNotificationsPlugin>();
  const channel = AndroidNotificationChannel(
    'calls',
    'Звонки',
    description: 'Входящие звонки свяzь',
    importance: Importance.max,
    playSound: true,
  );
  await android?.createNotificationChannel(channel);

  final video = data['callType'] == 'video';
  final caller = data['callerName']?.toString() ?? 'Собеседник';
  await plugin.show(
    callId.hashCode,
    caller,
    video ? 'Входящий видеозвонок' : 'Входящий аудиозвонок',
    const NotificationDetails(
      android: AndroidNotificationDetails(
        'calls',
        'Звонки',
        channelDescription: 'Входящие звонки свяzь',
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        playSound: true,
        ticker: 'Входящий звонок',
      ),
    ),
    payload: jsonEncode(data),
  );
}

class PushNotificationService {
  PushNotificationService._();
  static final PushNotificationService instance = PushNotificationService._();

  static const _storage = FlutterSecureStorage();
  static const _deviceIdKey = 'svyaz_push_device_id';
  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _foregroundSubscription;
  StreamSubscription<RemoteMessage>? _openedAppSubscription;
  bool _initialized = false;
  final StreamController<Map<String, dynamic>> _callEvents =
      StreamController<Map<String, dynamic>>.broadcast();
  Map<String, dynamic>? _pendingCallEvent;

  Stream<Map<String, dynamic>> get callEvents => _callEvents.stream;

  Map<String, dynamic>? takePendingCallEvent() {
    final event = _pendingCallEvent;
    _pendingCallEvent = null;
    return event;
  }

  void _publishCallData(Map<String, dynamic> data) {
    final kind = data['kind']?.toString();
    final type = data['type']?.toString();
    if (kind != 'call' && type != 'incoming_call') return;
    final callId = data['callId']?.toString() ?? data['id']?.toString() ?? '';
    if (callId.isEmpty) return;
    final event = <String, dynamic>{
      'type': 'call_incoming',
      'call': <String, dynamic>{
        'id': callId,
        'conversationId': data['conversationId']?.toString() ?? '',
        'callType': data['callType']?.toString() ?? 'audio',
        'callerId': int.tryParse(data['senderId']?.toString() ?? ''),
        'callerName': data['callerName']?.toString() ??
            data['title']?.toString() ??
            'Собеседник',
        'status': 'ringing',
      },
    };
    _pendingCallEvent = event;
    _callEvents.add(event);
  }

  void _handleLocalNotificationTap(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) {
        _publishCallData(Map<String, dynamic>.from(decoded));
      }
    } catch (e) {
      debugPrint('свяzь: некорректные данные уведомления: $e');
    }
  }

  Future<void> initialize() async {
    if (_initialized) return;
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: android);
    await _local.initialize(
      settings,
      onDidReceiveNotificationResponse: _handleLocalNotificationTap,
    );
    final androidPlugin = _local.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();

    const messagesChannel = AndroidNotificationChannel(
      'messages',
      'Сообщения',
      description: 'Новые сообщения мессенджера свяzь',
      importance: Importance.max,
      playSound: true,
    );

    const callsChannel = AndroidNotificationChannel(
      'calls',
      'Звонки',
      description: 'Входящие звонки и демонстрации экрана',
      importance: Importance.max,
      playSound: true,
    );

    await androidPlugin?.createNotificationChannel(messagesChannel);
    await androidPlugin?.createNotificationChannel(callsChannel);
    FirebaseMessaging.onBackgroundMessage(svyazFirebaseBackgroundHandler);
    await FirebaseMessaging.instance
        .setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );
    _foregroundSubscription =
        FirebaseMessaging.onMessage.listen(_showForeground);
    _openedAppSubscription =
        FirebaseMessaging.onMessageOpenedApp.listen((message) {
      _publishCallData(message.data);
    });
    final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
    if (initialMessage != null) _publishCallData(initialMessage.data);
    // Also recover taps on local notifications created by the background
    // handler (including data-only FCM messages).
    final launchDetails = await _local.getNotificationAppLaunchDetails();
    final launchPayload = launchDetails?.notificationResponse?.payload;
    if (launchDetails?.didNotificationLaunchApp == true &&
        launchPayload != null &&
        launchPayload.isNotEmpty) {
      try {
        final decoded = jsonDecode(launchPayload);
        if (decoded is Map)
          _publishCallData(Map<String, dynamic>.from(decoded));
      } catch (e) {
        debugPrint('свяzь: не удалось восстановить вызов из уведомления: $e');
      }
    }
    _initialized = true;
  }

  Future<void> registerCurrentDevice() async {
    if (!_initialized) await initialize();
    final network = NetworkService.instance;
    if (network.token == null || network.token!.isEmpty) return;

    final permission = await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    if (permission.authorizationStatus == AuthorizationStatus.denied) return;

    final fcmToken = await FirebaseMessaging.instance.getToken();
    if (fcmToken == null || fcmToken.isEmpty) return;
    final deviceId = await _getDeviceId();
    await network.registerPushDevice(tokenValue: fcmToken, deviceId: deviceId);

    await _tokenSubscription?.cancel();
    _tokenSubscription =
        FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
      try {
        await NetworkService.instance.registerPushDevice(
          tokenValue: newToken,
          deviceId: await _getDeviceId(),
        );
      } catch (e) {
        debugPrint('свяzь: не удалось обновить push-токен: $e');
      }
    });
  }

  Future<String> _getDeviceId() async {
    var id = await _storage.read(key: _deviceIdKey);
    if (id == null || id.isEmpty) {
      id = const Uuid().v4();
      await _storage.write(key: _deviceIdKey, value: id);
    }
    return id;
  }

  Future<void> _showForeground(RemoteMessage message) async {
    final isCall = message.data['kind'] == 'call' ||
        message.data['type'] == 'incoming_call';
    if (isCall) {
      // In foreground, open the in-app incoming-call dialog instead of
      // stacking a system notification on top of it.
      _publishCallData(message.data);
      return;
    }
    final notification = message.notification;
    final title =
        notification?.title ?? message.data['title']?.toString() ?? 'свяzь';
    final body = notification?.body ??
        message.data['body']?.toString() ??
        'Новое уведомление';

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'messages',
        'Сообщения',
        channelDescription: 'Новые сообщения мессенджера свяzь',
        importance: Importance.max,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
        ticker: 'свяzь',
      ),
    );
    await _local.show(
      message.messageId?.hashCode ??
          DateTime.now().millisecondsSinceEpoch ~/ 1000,
      title,
      body,
      details,
      payload: jsonEncode(message.data),
    );
  }

  Future<void> unregisterCurrentDevice() async {
    final current = await FirebaseMessaging.instance.getToken();
    if (current != null &&
        current.isNotEmpty &&
        NetworkService.instance.token != null) {
      try {
        await NetworkService.instance.unregisterPushDevice(current);
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    await _tokenSubscription?.cancel();
    await _foregroundSubscription?.cancel();
    await _openedAppSubscription?.cancel();
    await _callEvents.close();
    _tokenSubscription = null;
    _foregroundSubscription = null;
    _openedAppSubscription = null;
  }
}
