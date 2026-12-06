import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../models/message.dart';
import '../network/network_service.dart';
import 'crypto_service.dart';
import 'identity.dart';

/// Client-side message encryption for all registered devices in a conversation.
/// The server stores and relays the opaque JSON envelope only.
class ChatEncryption {
  ChatEncryption({NetworkService? network})
      : _network = network ?? NetworkService.instance;

  final NetworkService _network;
  final CryptoService _crypto = CryptoService();
  final Ed25519 _signer = Ed25519();
  final Map<int, List<Map<String, dynamic>>> _deviceCache = {};

  Future<String> encryptText({
    required String text,
    required int currentUserId,
    required bool isGroup,
    required int peerId,
    required String conversationId,
  }) async {
    final identity = await SvyazIdentity.loadOrCreate();
    final userIds = <int>{currentUserId};
    if (isGroup) {
      final members = await _network.groupMembers(conversationId);
      for (final member in members) {
        final id = int.tryParse('${member['id']}');
        if (id != null && id > 0) userIds.add(id);
      }
    } else {
      if (peerId <= 0) throw Exception('Не удалось определить собеседника.');
      userIds.add(peerId);
    }

    final devices = <Map<String, dynamic>>[];
    for (final userId in userIds) {
      final userDevices = await _devicesFor(userId);
      if (userDevices.isEmpty) {
        throw Exception(
            'У участника с ID $userId нет зарегистрированного устройства. Отправка без шифрования запрещена.');
      }
      devices.addAll(userDevices);
    }

    final envelopes = <Map<String, dynamic>>[];
    for (final device in devices) {
      final deviceId = (device['id'] ?? '').toString();
      final publicKeyText = (device['encryptionPublicKey'] ?? '').toString();
      if (deviceId.isEmpty || publicKeyText.isEmpty) {
        throw Exception(
            'В каталоге найдено некорректное криптографическое устройство.');
      }

      final remoteKey = SimplePublicKey(
        base64Decode(publicKeyText),
        type: KeyPairType.x25519,
      );
      final sharedKey = await _crypto.deriveSharedKey(
        identity.encryptionPrivateKey,
        remoteKey,
      );
      final encrypted = await _crypto.encrypt(text, sharedKey);

      final unsigned = <String, dynamic>{
        'version': 1,
        'senderUserId': currentUserId,
        'senderDeviceId': identity.deviceId,
        'recipientDeviceId': deviceId,
        'conversationId': conversationId,
        'ciphertext': encrypted['ciphertext'],
        'nonce': encrypted['nonce'],
        'mac': encrypted['mac'],
      };
      final signature = await _signer.sign(
        utf8.encode(jsonEncode(unsigned)),
        keyPair: identity.signingPrivateKey,
      );
      envelopes.add({
        ...unsigned,
        'signature': base64Encode(signature.bytes),
      });
    }

    final body = jsonEncode({
      'format': 'svyaz-e2ee-v1',
      'envelopes': envelopes,
    });
    if (body.length > 32000) {
      throw Exception(
          'Зашифрованное сообщение слишком большое. Уменьшите текст или число устройств участников.');
    }
    return body;
  }

  Future<SvyazMessage> decryptMessage(
    SvyazMessage message, {
    required int currentUserId,
  }) async {
    if (!message.encrypted || message.messageType != 'text') return message;

    final decoded = jsonDecode(message.body);
    if (decoded is! Map || decoded['format'] != 'svyaz-e2ee-v1') {
      throw Exception('Неизвестный формат зашифрованного сообщения.');
    }
    final envelopes = (decoded['envelopes'] as List? ?? [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();

    final identity = await SvyazIdentity.loadOrCreate();
    final envelope = envelopes.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['recipientDeviceId'] == identity.deviceId,
          orElse: () => null,
        );
    if (envelope == null) {
      throw Exception('Для этого устройства нет ключа сообщения.');
    }

    if (envelope['conversationId'] != message.conversationId ||
        '${envelope['senderUserId']}' != message.senderId) {
      throw Exception('Сообщение не соответствует отправителю или чату.');
    }
    final senderDeviceId = (envelope['senderDeviceId'] ?? '').toString();
    final senderDevices = await _devicesFor(int.parse(message.senderId));
    final senderDevice = senderDevices.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['id'] == senderDeviceId,
          orElse: () => null,
        );
    if (senderDevice == null) {
      throw Exception('Не найден открытый ключ устройства отправителя.');
    }

    final signingKeyText = (senderDevice['signingPublicKey'] ?? '').toString();
    final encryptionKeyText =
        (senderDevice['encryptionPublicKey'] ?? '').toString();
    if (signingKeyText.isEmpty || encryptionKeyText.isEmpty) {
      throw Exception('В каталоге отсутствует ключ отправителя.');
    }

    final signatureBytes =
        base64Decode((envelope['signature'] ?? '').toString());
    final unsigned = <String, dynamic>{
      'version': envelope['version'],
      'senderUserId': envelope['senderUserId'],
      'senderDeviceId': envelope['senderDeviceId'],
      'recipientDeviceId': envelope['recipientDeviceId'],
      'conversationId': envelope['conversationId'],
      'ciphertext': envelope['ciphertext'],
      'nonce': envelope['nonce'],
      'mac': envelope['mac'],
    };
    final signingPublicKey = SimplePublicKey(
      base64Decode(signingKeyText),
      type: KeyPairType.ed25519,
    );
    final valid = await _signer.verify(
      utf8.encode(jsonEncode(unsigned)),
      signature: Signature(signatureBytes, publicKey: signingPublicKey),
    );
    if (!valid) throw Exception('Подпись сообщения не прошла проверку.');

    final senderEncryptionKey = SimplePublicKey(
      base64Decode(encryptionKeyText),
      type: KeyPairType.x25519,
    );
    final sharedKey = await _crypto.deriveSharedKey(
      identity.encryptionPrivateKey,
      senderEncryptionKey,
    );
    final plaintext = await _crypto.decrypt({
      'ciphertext': envelope['ciphertext'].toString(),
      'nonce': envelope['nonce'].toString(),
      'mac': envelope['mac'].toString(),
    }, sharedKey);
    return message.copyWith(body: plaintext);
  }

  Future<List<Map<String, dynamic>>> _devicesFor(int userId) async {
    final cached = _deviceCache[userId];
    if (cached != null) return cached;
    final devices = await _network.cryptoDevices(userId);
    _deviceCache[userId] = devices;
    return devices;
  }

  void clearCache() => _deviceCache.clear();
}
