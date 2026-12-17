import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

// Mirrors DmRepository's scheme: both sides must derive the same key and decrypt.
void main() {
  test('x25519 + hkdf + aes-gcm round trip, wrong passphrase fails', () async {
    final x = X25519();
    final gcm = AesGcm.with256bits();
    final a = await x.newKeyPair(), b = await x.newKeyPair();
    final pa = base64.encode((await a.extractPublicKey()).bytes), pb = base64.encode((await b.extractPublicKey()).bytes);
    Future<SecretKey> k(SimpleKeyPair me, String peer) async {
      final s = await x.sharedSecretKey(keyPair: me, remotePublicKey: SimplePublicKey(base64.decode(peer), type: KeyPairType.x25519));
      return Hkdf(hmac: Hmac.sha256(), outputLength: 32)
          .deriveKey(secretKey: s, nonce: utf8.encode('anivio-dm-v1'), info: utf8.encode(([pa, pb]..sort()).join('|')));
    }
    final box = await gcm.encrypt(utf8.encode('مرحبا hello'), secretKey: await k(a, pb));
    final re = SecretBox.fromConcatenation([...box.nonce, ...base64.decode(base64.encode(box.concatenation(nonce: false)))], nonceLength: 12, macLength: 16);
    expect(utf8.decode(await gcm.decrypt(re, secretKey: await k(b, pa))), 'مرحبا hello');
    final pw = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 1000, bits: 256);
    final sealed = await gcm.encrypt([1, 2, 3], secretKey: await pw.deriveKeyFromPassword(password: 'good', nonce: [9, 9]));
    expect(() async => gcm.decrypt(sealed, secretKey: await pw.deriveKeyFromPassword(password: 'bad', nonce: [9, 9])), throwsA(anything));
  });
}
