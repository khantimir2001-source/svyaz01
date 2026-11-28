import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../network/network_service.dart';

/// Persistent per-installation identity. Private key material is stored only
/// in Android Keystore-backed FlutterSecureStorage, never uploaded to server.
class SvyazIdentity {
  SvyazIdentity({
    required this.deviceId,
    required this.encryptionPrivateKey,
    required this.signingPrivateKey,
    required this.encryptionPublicKey,
    required this.signingPublicKey,
  });

  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const _deviceKey = 'svyaz_crypto_device_id';
  static const _xPrivateKey = 'svyaz_crypto_x25519_private';
  static const _edPrivateKey = 'svyaz_crypto_ed25519_private';

  final String deviceId;
  final SimpleKeyPair encryptionPrivateKey;
  final SimpleKeyPair signingPrivateKey;
  final SimplePublicKey encryptionPublicKey;
  final SimplePublicKey signingPublicKey;

  static Future<SvyazIdentity> loadOrCreate() async {
    final x25519 = X25519();
    final ed25519 = Ed25519();

    var deviceId = await _storage.read(key: _deviceKey);
    var xSeed = await _storage.read(key: _xPrivateKey);
    var edSeed = await _storage.read(key: _edPrivateKey);

    if (deviceId == null || xSeed == null || edSeed == null) {
      final xPair = await x25519.newKeyPair();
      final edPair = await ed25519.newKeyPair();
      final xBytes = await xPair.extractPrivateKeyBytes();
      final edBytes = await edPair.extractPrivateKeyBytes();
      deviceId = const Uuid().v4();
      xSeed = base64Encode(xBytes);
      edSeed = base64Encode(edBytes);
      await _storage.write(key: _deviceKey, value: deviceId);
      await _storage.write(key: _xPrivateKey, value: xSeed);
      await _storage.write(key: _edPrivateKey, value: edSeed);
    }

    final xPair = await x25519.newKeyPairFromSeed(base64Decode(xSeed));
    final edPair = await ed25519.newKeyPairFromSeed(base64Decode(edSeed));
    return SvyazIdentity(
      deviceId: deviceId,
      encryptionPrivateKey: xPair,
      signingPrivateKey: edPair,
      encryptionPublicKey: await xPair.extractPublicKey(),
      signingPublicKey: await edPair.extractPublicKey(),
    );
  }

  Future<void> publish(NetworkService network) async {
    await network.registerCryptoDevice(
      deviceId: deviceId,
      encryptionPublicKey: base64Encode(encryptionPublicKey.bytes),
      signingPublicKey: base64Encode(signingPublicKey.bytes),
    );
  }
}
