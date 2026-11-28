import 'dart:convert';
import 'package:cryptography/cryptography.dart';

class CryptoService {
  final AesGcm cipher = AesGcm.with256bits();

  Future<SecretKey> deriveSharedKey(
    SimpleKeyPair privateKey,
    SimplePublicKey remotePublicKey,
  ) async {
    return X25519().sharedSecretKey(
      keyPair: privateKey,
      remotePublicKey: remotePublicKey,
    );
  }

  Future<Map<String, String>> encrypt(
    String text,
    SecretKey key,
  ) async {
    final box = await cipher.encryptString(text, secretKey: key);
    return {
      'ciphertext': base64Encode(box.cipherText),
      'nonce': base64Encode(box.nonce),
      'mac': base64Encode(box.mac.bytes),
    };
  }

  Future<String> decrypt(
    Map<String, String> data,
    SecretKey key,
  ) async {
    final box = SecretBox(
      base64Decode(data['ciphertext']!),
      nonce: base64Decode(data['nonce']!),
      mac: Mac(base64Decode(data['mac']!)),
    );
    return cipher.decryptString(box, secretKey: key);
  }
}
