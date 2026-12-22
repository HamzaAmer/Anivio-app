import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../supabase/supabase_client.dart';

enum DmKeyState { ready, needsSetup, needsRestore }

class DmThread {
  const DmThread(
    this.id,
    this.otherId,
    this.username,
    this.preview,
    this.at,
    this.unread,
  );
  final String id, otherId, username;
  final String? preview;
  final DateTime at;
  final int unread;
}

class DmMessage {
  const DmMessage(this.id, this.mine, this.text, this.at);
  final String id;
  final bool mine;
  final String? text; // null = could not be decrypted
  final DateTime at;
}

/// End-to-end encrypted direct messages (0005).
/// X25519 key agreement, HKDF-SHA256, AES-256-GCM from the `cryptography` package.
/// The private key stays in the iOS Keychain; the server holds ciphertext, public keys and a
/// passphrase-encrypted backup of the private key, so it can never read a message.
class DmRepository {
  DmRepository(this._sb, [FlutterSecureStorage? store])
    : _store = store ?? const FlutterSecureStorage();
  final SupabaseClient _sb;
  final FlutterSecureStorage _store;

  static final _x = X25519();
  static final _gcm = AesGcm.with256bits();
  static const _kdfIterations = 210000;

  String get _me => _sb.session?.userId ?? '';
  String get _storeKey => 'anivio_dm_key_$_me';
  SimpleKeyPair? _pair;
  String? _pubB64;

  String get myPublicKey => _pubB64 ?? '';

  Future<DmKeyState> state() async {
    final local = await _store.read(key: _storeKey);
    final row = (await _sb.rpc('get_my_dm_keys')) as List;
    final serverPub = row.isEmpty
        ? null
        : (row.first as Map)['dm_public_key'] as String?;
    if (local != null && serverPub != null) {
      final pair = await _x.newKeyPairFromSeed(base64.decode(local));
      final pub = base64.encode((await pair.extractPublicKey()).bytes);
      if (pub == serverPub) {
        _pair = pair;
        _pubB64 = pub;
        return DmKeyState.ready;
      }
    }
    return serverPub == null ? DmKeyState.needsSetup : DmKeyState.needsRestore;
  }

  List<int> _rand(int n) {
    final r = Random.secure();
    return List<int>.generate(n, (_) => r.nextInt(256));
  }

  Future<SecretKey> _passKey(String pass, List<int> salt, int iter) => Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: iter,
    bits: 256,
  ).deriveKeyFromPassword(password: pass, nonce: salt);

  /// First time: make the keypair, keep the private key in the Keychain, upload the public key and the encrypted backup.
  Future<void> setup(String passphrase) async {
    final seed = _rand(32);
    final pair = await _x.newKeyPairFromSeed(seed);
    final pub = base64.encode((await pair.extractPublicKey()).bytes);
    final salt = _rand(16);
    final box = await _gcm.encrypt(
      seed,
      secretKey: await _passKey(passphrase, salt, _kdfIterations),
    );
    final backup = jsonEncode({
      'v': 1,
      'iter': _kdfIterations,
      'salt': base64.encode(salt),
      'nonce': base64.encode(box.nonce),
      'ct': base64.encode(box.concatenation(nonce: false)),
    });
    await _sb.rpc('set_dm_keys', {'pub': pub, 'backup': backup});
    await _store.write(key: _storeKey, value: base64.encode(seed));
    _pair = pair;
    _pubB64 = pub;
  }

  /// After reinstall: decrypt the backup with the passphrase. Throws if the passphrase is wrong.
  Future<void> restore(String passphrase) async {
    final row = (await _sb.rpc('get_my_dm_keys')) as List;
    final m = row.first as Map;
    final b = jsonDecode(m['dm_key_backup'] as String) as Map;
    final key = await _passKey(
      passphrase,
      base64.decode(b['salt'] as String),
      b['iter'] as int,
    );
    final ct = base64.decode(b['ct'] as String);
    final box = SecretBox.fromConcatenation(
      [...base64.decode(b['nonce'] as String), ...ct],
      nonceLength: 12,
      macLength: 16,
    );
    final seed = await _gcm.decrypt(
      box,
      secretKey: key,
    ); // wrong passphrase -> SecretBoxAuthenticationError
    final pair = await _x.newKeyPairFromSeed(seed);
    final pub = base64.encode((await pair.extractPublicKey()).bytes);
    if (pub != m['dm_public_key']) throw StateError('backup does not match');
    await _store.write(key: _storeKey, value: base64.encode(seed));
    _pair = pair;
    _pubB64 = pub;
  }

  Future<SecretKey> _shared(String peerPub, String pubA, String pubB) async {
    final shared = await _x.sharedSecretKey(
      keyPair: _pair!,
      remotePublicKey: SimplePublicKey(
        base64.decode(peerPub),
        type: KeyPairType.x25519,
      ),
    );
    final pks = [pubA, pubB]..sort();
    return Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: shared,
      nonce: utf8.encode('anivio-dm-v1'),
      info: utf8.encode(pks.join('|')),
    );
  }

  /// Short number both people can compare out loud to confirm nobody swapped keys.
  Future<String> safetyNumber(String peerPub) async {
    final pks = [myPublicKey, peerPub]..sort();
    final h = await Sha256().hash(utf8.encode(pks.join('|')));
    final n = h.bytes.take(10).map((b) => b.toString().padLeft(3, '0')).join();
    return [for (var i = 0; i < n.length; i += 5) n.substring(i, i + 5)]
        .join(' ');
  }

  Future<String> startWith(String username) async =>
      (await _sb.rpc('start_dm', {'target': username.toLowerCase()})) as String;

  Future<List<DmThread>> inbox() async {
    final rows = (await _sb.rpc('dm_inbox')) as List;
    final out = <DmThread>[];
    for (final r in rows) {
      final m = r as Map;
      String? preview;
      if (m['last_body'] != null) {
        preview = await _open(
          m['last_body'],
          m['last_nonce'],
          m['last_sender_pk'],
          m['last_recipient_pk'],
        );
      }
      out.add(
        DmThread(
          m['conversation_id'] as String,
          m['other_id'] as String,
          (m['other_username'] ?? '') as String,
          preview,
          DateTime.parse(m['last_at'] as String),
          (m['unread'] ?? 0) as int,
        ),
      );
    }
    return out;
  }

  Future<String?> _open(
    String body,
    String nonce,
    String senderPk,
    String recipientPk,
  ) async {
    try {
      final peer = senderPk == myPublicKey ? recipientPk : senderPk;
      final key = await _shared(peer, senderPk, recipientPk);
      final box = SecretBox.fromConcatenation(
        [...base64.decode(nonce), ...base64.decode(body)],
        nonceLength: 12,
        macLength: 16,
      );
      return utf8.decode(await _gcm.decrypt(box, secretKey: key));
    } catch (_) {
      return null;
    }
  }

  Future<List<DmMessage>> messages(String conv, {int limit = 60}) async {
    final rows = await _sb.select(
      'dm_messages',
      query:
          'select=id,sender_id,body,nonce,sender_pk,recipient_pk,created_at&conversation_id=eq.$conv&order=created_at.desc&limit=$limit',
    );
    final out = <DmMessage>[];
    for (final r in rows) {
      final m = r as Map;
      out.add(
        DmMessage(
          m['id'] as String,
          m['sender_id'] == _me,
          await _open(m['body'], m['nonce'], m['sender_pk'], m['recipient_pk']),
          DateTime.parse(m['created_at'] as String),
        ),
      );
    }
    await _sb.rpc('mark_dm_read', {'conv': conv});
    return out.reversed.toList();
  }

  Future<void> send(String conv, String text) async {
    final peer = (await _sb.rpc('dm_peer_key', {'conv': conv})) as String?;
    if (peer == null) throw StateError('peer has no key yet');
    final key = await _shared(peer, myPublicKey, peer);
    final box = await _gcm.encrypt(
      utf8.encode(text.trim()),
      secretKey: key,
      nonce: _rand(12),
    );
    await _sb.insert('dm_messages', {
      'conversation_id': conv,
      'sender_id': _me,
      'body': base64.encode(box.concatenation(nonce: false)),
      'nonce': base64.encode(box.nonce),
      'sender_pk': myPublicKey,
      'recipient_pk': peer,
    });
  }

  Future<void> block(String userId) =>
      _sb.insert('user_blocks', {'blocker_id': _me, 'blocked_id': userId});

  Future<void> report(
    String type,
    String targetId, {
    String reason = '',
    String evidence = '',
  }) => _sb.insert('reports', {
    'reporter_id': _me,
    'target_type': type,
    'target_id': targetId,
    'reason': reason,
    'evidence': evidence,
  });
}
