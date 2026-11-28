import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../network/network_service.dart';

@pragma('vm:entry-point')
Future<void> svyazFirebaseBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  // Background notification messages are displayed by Android automatically.
  // Data-only call events will be handled by the call integration stage.
}

class PushNotificationService {
  PushNotificationService._();
  static final PushNotificationService instance = PushNotificationService._();

  static const _storage = FlutterSecureStorage();
  static const _deviceIdKey = 'svyaz_push_device_id';
  final FlutterLocalNotificationsPlugin _local = FlutterLocalNotificationsPlugin();
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _foregroundSubscription;
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: android);
    await _local.initialize(settings);
    final androidPlugin = _local.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();

    const messagesChannel = AndroidNotificationChannel(
      'messages',
      'Сообщения',
      description: 'Новые сообщения мессенджера связЬ',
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
    await FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(
      alert: true, badge: true, sound: true,
    );
    _foregroundSubscription = FirebaseMessaging.onMessage.listen(_showForeground);
    _initialized = true;
  }

  Future<void> registerCurrentDevice() async {
    if (!_initialized) await initialize();
    final network = NetworkService.instance;
    if (network.token == null || network.token!.isEmpty) return;

    final permission = await FirebaseMessaging.instance.requestPermission(
      alert: true, badge: true, sound: true,
    );
    if (permission.authorizationStatus == AuthorizationStatus.denied) return;

    final fcmToken = await FirebaseMessaging.instance.getToken();
    if (fcmToken == null || fcmToken.isEmpty) return;
    final deviceId = await _getDeviceId();
    await network.registerPushDevice(tokenValue: fcmToken, deviceId: deviceId);

    await _tokenSubscription?.cancel();
    _tokenSubscription = FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
      try {
        await NetworkService.instance.registerPushDevice(
          tokenValue: newToken,
          deviceId: await _getDeviceId(),
        );
      } catch (e) {
        debugPrint('связЬ: не удалось обновить push-токен: $e');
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
    final notification = message.notification;
    final title = notification?.title ?? message.data['title']?.toString() ?? 'связЬ';
    final body = notification?.body ?? message.data['body']?.toString() ?? 'Новое уведомление';
    final isCall = message.data['kind'] == 'call' ||
        message.data['type'] == 'incoming_call';
    final channelId = isCall ? 'calls' : 'messages';

    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        isCall ? 'Звонки' : 'Сообщения',
        channelDescription: isCall
            ? 'Входящие звонки и демонстрации экрана'
            : 'Новые сообщения мессенджера связЬ',
        importance: Importance.max,
        priority: Priority.high,
        category: isCall
            ? AndroidNotificationCategory.call
            : AndroidNotificationCategory.message,
        ticker: 'связЬ',
      ),
    );
    await _local.show(
      message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
      title,
      body,
      details,
      payload: jsonEncode(message.data),
    );
  }

  Future<void> unregisterCurrentDevice() async {
    final current = await FirebaseMessaging.instance.getToken();
    if (current != null && current.isNotEmpty && NetworkService.instance.token != null) {
      try { await NetworkService.instance.unregisterPushDevice(current); } catch (_) {}
    }
  }

  Future<void> dispose() async {
    await _tokenSubscription?.cancel();
    await _foregroundSubscription?.cancel();
    _tokenSubscription = null;
    _foregroundSubscription = null;
  }
}
