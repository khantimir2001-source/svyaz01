import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:path_provider/path_provider.dart';

import '../models/message.dart';
import '../network/network_service.dart';
import 'crypto_service.dart';
import 'identity.dart';

class EncryptedMediaPayload {
  const EncryptedMediaPayload({
    required this.file,
    required this.manifest,
  });

  final File file;
  final String manifest;
}

/// Encrypts media locally before upload. The server receives ciphertext only.
/// A random media key encrypts the file once; that key is wrapped separately
/// for every registered device in the conversation.
class MediaEncryption {
  MediaEncryption({NetworkService? network})
      : _network = network ?? NetworkService.instance;

  final NetworkService _network;
  final CryptoService _crypto = CryptoService();
  final Ed25519 _signer = Ed25519();
  final Sha256 _hash = Sha256();
  final Map<int, List<Map<String, dynamic>>> _deviceCache = {};

  Future<EncryptedMediaPayload> encryptFile({
    required File source,
    required int currentUserId,
    required bool isGroup,
    required int peerId,
    required String conversationId,
    required String mediaType,
  }) async {
    final identity = await SvyazIdentity.loadOrCreate();
    final userIds = await _conversationUserIds(
      currentUserId: currentUserId,
      isGroup: isGroup,
      peerId: peerId,
      conversationId: conversationId,
    );

    final devices = <Map<String, dynamic>>[];
    for (final userId in userIds) {
      final userDevices = await _devicesFor(userId);
      if (userDevices.isEmpty) {
        throw Exception(
          'У участника с ID $userId нет зарегистрированного устройства. '
          'Отправка медиа без шифрования запрещена.',
        );
      }
      devices.addAll(userDevices);
    }

    final sourceLength = await source.length();
    if (sourceLength == 0) throw Exception('Медиафайл пуст.');
    if (sourceLength > 40 * 1024 * 1024) {
      throw Exception('Медиафайл превышает лимит сервера 40 МБ.');
    }
    final sourceBytes = await source.readAsBytes();
    final mediaKey = await AesGcm.with256bits().newSecretKey();
    final mediaKeyBytes = await mediaKey.extractBytes();
    final box = await AesGcm.with256bits().encrypt(
      sourceBytes,
      secretKey: mediaKey,
    );
    final encryptedBytes = box.cipherText;
    final digest = base64Encode((await _hash.hash(encryptedBytes)).bytes);

    final temp = await getTemporaryDirectory();
    final encryptedFile = File(
      '${temp.path}/svyaz_encrypted_${DateTime.now().microsecondsSinceEpoch}.bin',
    );
    await encryptedFile.writeAsBytes(encryptedBytes, flush: true);

    try {
      final envelopes = <Map<String, dynamic>>[];
      for (final device in devices) {
        final deviceId = (device['id'] ?? '').toString();
        final publicKeyText =
            (device['encryptionPublicKey'] ?? '').toString();
        if (deviceId.isEmpty || publicKeyText.isEmpty) {
          throw Exception('В каталоге найдено некорректное устройство.');
        }

        final remoteKey = SimplePublicKey(
          base64Decode(publicKeyText),
          type: KeyPairType.x25519,
        );
        final sharedKey = await _crypto.deriveSharedKey(
          identity.encryptionPrivateKey,
          remoteKey,
        );
        final wrappedKey = await _crypto.encrypt(
          base64Encode(mediaKeyBytes),
          sharedKey,
        );

        final unsigned = <String, dynamic>{
          'version': 1,
          'senderUserId': currentUserId,
          'senderDeviceId': identity.deviceId,
          'recipientDeviceId': deviceId,
          'conversationId': conversationId,
          'mediaType': mediaType,
          'ciphertextSha256': digest,
          'fileNonce': base64Encode(box.nonce),
          'fileMac': base64Encode(box.mac.bytes),
          'wrappedKey': wrappedKey,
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

      final manifest = jsonEncode({
        'format': 'svyaz-media-e2ee-v1',
        'envelopes': envelopes,
      });
      if (manifest.length > 32000) {
        throw Exception('Слишком много устройств для отправки этого медиа.');
      }
      return EncryptedMediaPayload(file: encryptedFile, manifest: manifest);
    } catch (_) {
      if (await encryptedFile.exists()) await encryptedFile.delete();
      rethrow;
    }
  }

  Future<File> decryptFile({
    required SvyazMessage message,
    required File encryptedFile,
    required String extension,
  }) async {
    if (!message.encrypted || message.attachmentId == null) {
      throw Exception('Медиа не помечено как зашифрованное.');
    }

    final decoded = jsonDecode(message.body);
    if (decoded is! Map || decoded['format'] != 'svyaz-media-e2ee-v1') {
      throw Exception('Неизвестный формат зашифрованного медиа.');
    }
    final envelopes = (decoded['envelopes'] as List? ?? [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();

    final identity = await SvyazIdentity.loadOrCreate();
    Map<String, dynamic>? envelope;
    for (final item in envelopes) {
      if (item['recipientDeviceId'] == identity.deviceId) {
        envelope = item;
        break;
      }
    }
    if (envelope == null) {
      throw Exception('Для этого устройства нет ключа медиафайла.');
    }

    if ('${envelope['conversationId']}' != message.conversationId ||
        '${envelope['senderUserId']}' != message.senderId ||
        '${envelope['mediaType']}' != message.messageType) {
      throw Exception('Медиа не соответствует отправителю, чату или типу.');
    }

    final encryptedBytes = await encryptedFile.readAsBytes();
    final digest = base64Encode((await _hash.hash(encryptedBytes)).bytes);
    if (digest != envelope['ciphertextSha256']) {
      throw Exception('Контрольная сумма медиа не совпадает.');
    }

    final senderId = int.tryParse(message.senderId);
    if (senderId == null) throw Exception('Некорректный ID отправителя.');
    final senderDevices = await _devicesFor(senderId);
    Map<String, dynamic>? senderDevice;
    for (final item in senderDevices) {
      if (item['id'] == envelope['senderDeviceId']) {
        senderDevice = item;
        break;
      }
    }
    if (senderDevice == null) {
      throw Exception('Не найдено устройство отправителя.');
    }

    final signingText = (senderDevice['signingPublicKey'] ?? '').toString();
    final encryptionText =
        (senderDevice['encryptionPublicKey'] ?? '').toString();
    if (signingText.isEmpty || encryptionText.isEmpty) {
      throw Exception('В каталоге отсутствует ключ отправителя.');
    }

    final wrappedKey = Map<String, dynamic>.from(
      envelope['wrappedKey'] as Map,
    );
    final unsigned = <String, dynamic>{
      'version': envelope['version'],
      'senderUserId': envelope['senderUserId'],
      'senderDeviceId': envelope['senderDeviceId'],
      'recipientDeviceId': envelope['recipientDeviceId'],
      'conversationId': envelope['conversationId'],
      'mediaType': envelope['mediaType'],
      'ciphertextSha256': envelope['ciphertextSha256'],
      'fileNonce': envelope['fileNonce'],
      'fileMac': envelope['fileMac'],
      'wrappedKey': wrappedKey,
    };
    final valid = await _signer.verify(
      utf8.encode(jsonEncode(unsigned)),
      signature: Signature(
        base64Decode('${envelope['signature']}'),
        publicKey: SimplePublicKey(
          base64Decode(signingText),
          type: KeyPairType.ed25519,
        ),
      ),
    );
    if (!valid) throw Exception('Подпись медиа не прошла проверку.');

    final sharedKey = await _crypto.deriveSharedKey(
      identity.encryptionPrivateKey,
      SimplePublicKey(
        base64Decode(encryptionText),
        type: KeyPairType.x25519,
      ),
    );
    final mediaKeyText = await _crypto.decrypt({
      'ciphertext': '${wrappedKey['ciphertext']}',
      'nonce': '${wrappedKey['nonce']}',
      'mac': '${wrappedKey['mac']}',
    }, sharedKey);
    final mediaKey = SecretKey(base64Decode(mediaKeyText));
    final clearBytes = await AesGcm.with256bits().decrypt(
      SecretBox(
        encryptedBytes,
        nonce: base64Decode('${envelope['fileNonce']}'),
        mac: Mac(base64Decode('${envelope['fileMac']}')),
      ),
      secretKey: mediaKey,
    );

    final temp = await getTemporaryDirectory();
    final output = File(
      '${temp.path}/svyaz_decrypted_${message.id}.$extension',
    );
    await output.writeAsBytes(clearBytes, flush: true);
    return output;
  }

  Future<Set<int>> _conversationUserIds({
    required int currentUserId,
    required bool isGroup,
    required int peerId,
    required String conversationId,
  }) async {
    final ids = <int>{currentUserId};
    if (isGroup) {
      final members = await _network.groupMembers(conversationId);
      for (final member in members) {
        final id = int.tryParse(
          '${member['id'] ?? member['userId'] ?? member['user_id'] ?? ''}',
        );
        if (id != null && id > 0) ids.add(id);
      }
    } else {
      if (peerId <= 0) throw Exception('Не удалось определить собеседника.');
      ids.add(peerId);
    }
    return ids;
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
