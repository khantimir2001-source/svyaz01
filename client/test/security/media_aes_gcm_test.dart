import 'package:flutter_test/flutter_test.dart';
import 'package:cryptography/cryptography.dart';

void main() {
  group('AES-GCM media payload', () {
    final cipher = AesGcm.with256bits();

    test('encrypts and decrypts binary media bytes', () async {
      final key = await cipher.newSecretKey();
      final original = List<int>.generate(4096, (i) => (i * 37) % 256);

      final box = await cipher.encrypt(original, secretKey: key);
      expect(box.cipherText, isNot(equals(original)));

      final restored = await cipher.decrypt(box, secretKey: key);
      expect(restored, equals(original));
    });

    test('rejects modified ciphertext', () async {
      final key = await cipher.newSecretKey();
      final box = await cipher.encrypt(
        List<int>.generate(128, (i) => i),
        secretKey: key,
      );
      final changed = List<int>.from(box.cipherText);
      changed[0] ^= 0x01;

      await expectLater(
        cipher.decrypt(
          SecretBox(changed, nonce: box.nonce, mac: box.mac),
          secretKey: key,
        ),
        throwsA(anything),
      );
    });
  });
}
