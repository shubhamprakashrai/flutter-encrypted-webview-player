import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:path/path.dart' as p;

/// Reads `config.json` from the extracted package and decrypts the encrypted
/// media at runtime.
///
/// The plaintext is produced only in memory — the encrypted file on disk is
/// never overwritten with a decrypted copy.
class MediaDecryptor {
  MediaDecryptor._({
    required this.algorithm,
    required enc.Key key,
    required enc.IV iv,
    required Set<String> encryptedPaths,
  })  : _key = key,
        _iv = iv,
        _encryptedPaths = encryptedPaths;

  final String algorithm;
  final enc.Key _key;
  final enc.IV _iv;

  /// Relative paths (as written in config.json, e.g. `media/video/video2.mp4`)
  /// that are stored encrypted and must be decrypted before playback.
  final Set<String> _encryptedPaths;

  /// Parses `config.json` inside [packageDir] and builds a decryptor.
  static Future<MediaDecryptor> fromPackage(Directory packageDir) async {
    final configFile = File(p.join(packageDir.path, 'config.json'));
    final config = jsonDecode(await configFile.readAsString()) as Map<String, dynamic>;

    final aes = config['aes'] as Map<String, dynamic>;
    final algorithm = (aes['algorithm'] as String?) ?? 'aes-256-cbc';
    final key = enc.Key(_hexToBytes(aes['key'] as String));
    final iv = enc.IV(_hexToBytes(aes['iv'] as String));

    final encrypted = (config['encrypted_media'] as List<dynamic>? ?? <dynamic>[])
        .map((e) => _normalize(e as String))
        .toSet();

    return MediaDecryptor._(
      algorithm: algorithm,
      key: key,
      iv: iv,
      encryptedPaths: encrypted,
    );
  }

  /// Whether the given relative path is listed as encrypted in config.json.
  bool isEncrypted(String relativePath) =>
      _encryptedPaths.contains(_normalize(relativePath));

  /// Decrypts [cipherBytes] using AES-256-CBC with the configured key/iv.
  /// Returns the plaintext bytes (kept only in memory).
  Uint8List decrypt(Uint8List cipherBytes) {
    final encrypter = enc.Encrypter(enc.AES(_key, mode: enc.AESMode.cbc));
    final plain = encrypter.decryptBytes(
      enc.Encrypted(cipherBytes),
      iv: _iv,
    );
    return Uint8List.fromList(plain);
  }

  static String _normalize(String path) =>
      path.replaceAll('\\', '/').replaceAll(RegExp(r'^/+'), '');

  static Uint8List _hexToBytes(String hex) {
    final clean = hex.trim();
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}
