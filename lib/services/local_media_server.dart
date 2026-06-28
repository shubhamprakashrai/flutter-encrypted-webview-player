import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'media_decryptor.dart';

/// A tiny localhost HTTP server that serves the extracted player package to the
/// WebView.
///
/// Plain files are streamed straight from disk. The file(s) marked as encrypted
/// in `config.json` are decrypted in memory the first time they are requested
/// and served transparently, so `index.html` can keep referencing
/// `media/video/video2.mp4` without any change. The encrypted bytes on disk are
/// never replaced with plaintext.
///
/// HTTP Range requests are honoured for every media response so the WebView's
/// `<video>`/`<audio>` elements can seek.
class LocalMediaServer {
  LocalMediaServer({required this.rootDir, required this.decryptor});

  final Directory rootDir;
  final MediaDecryptor decryptor;

  HttpServer? _server;

  /// In-memory cache of decrypted media keyed by relative path, so we decrypt
  /// each encrypted file only once per session.
  final Map<String, Uint8List> _decryptedCache = {};

  /// The base URL (e.g. http://127.0.0.1:54213) once [start] has completed.
  String get baseUrl {
    final server = _server;
    if (server == null) throw StateError('Server not started');
    return 'http://${server.address.address}:${server.port}';
  }

  Future<void> start() async {
    // Port 0 lets the OS pick a free port; bound to loopback only.
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handle);
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    _decryptedCache.clear();
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      var rel = Uri.decodeComponent(request.uri.path);
      rel = rel.replaceAll(RegExp(r'^/+'), '');
      if (rel.isEmpty) rel = 'index.html';

      // Guard against path traversal outside the package directory.
      final fullPath = p.normalize(p.join(rootDir.path, rel));
      if (!p.isWithin(rootDir.path, fullPath) &&
          fullPath != p.normalize(p.join(rootDir.path, 'index.html'))) {
        await _notFound(request);
        return;
      }

      final contentType = _contentTypeFor(rel);

      if (decryptor.isEncrypted(rel)) {
        final bytes = await _decryptedBytes(rel, fullPath);
        if (bytes == null) {
          await _notFound(request);
          return;
        }
        await _serveBytes(request, bytes, contentType);
        return;
      }

      final file = File(fullPath);
      if (!await file.exists()) {
        await _notFound(request);
        return;
      }
      await _serveBytes(request, await file.readAsBytes(), contentType);
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {/* response already closed */}
    }
  }

  Future<Uint8List?> _decryptedBytes(String rel, String fullPath) async {
    final cached = _decryptedCache[rel];
    if (cached != null) return cached;

    final file = File(fullPath);
    if (!await file.exists()) return null;

    final cipher = await file.readAsBytes();
    final plain = decryptor.decrypt(cipher);
    _decryptedCache[rel] = plain;
    return plain;
  }

  /// Writes [bytes] to the response, honouring a `Range` header when present.
  Future<void> _serveBytes(
    HttpRequest request,
    Uint8List bytes,
    String contentType,
  ) async {
    final response = request.response;
    response.headers
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set(HttpHeaders.contentTypeHeader, contentType)
      ..set('Cache-Control', 'no-store');

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    final total = bytes.length;

    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final range = _parseRange(rangeHeader, total);
      if (range == null) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
        await response.close();
        return;
      }
      final (start, end) = range;
      response.statusCode = HttpStatus.partialContent;
      response.headers
        ..set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total')
        ..set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
      response.add(bytes.sublist(start, end + 1));
      await response.close();
      return;
    }

    response.statusCode = HttpStatus.ok;
    response.headers.set(HttpHeaders.contentLengthHeader, '$total');
    response.add(bytes);
    await response.close();
  }

  /// Parses `bytes=start-end` into an inclusive (start, end) pair.
  (int, int)? _parseRange(String header, int total) {
    final spec = header.substring('bytes='.length).split('-');
    if (spec.length != 2) return null;
    final startStr = spec[0].trim();
    final endStr = spec[1].trim();

    int start;
    int end;
    if (startStr.isEmpty) {
      // Suffix range: bytes=-N  -> last N bytes
      final n = int.tryParse(endStr);
      if (n == null) return null;
      start = total - n < 0 ? 0 : total - n;
      end = total - 1;
    } else {
      start = int.tryParse(startStr) ?? 0;
      end = endStr.isEmpty ? total - 1 : (int.tryParse(endStr) ?? total - 1);
    }
    if (start > end || start >= total) return null;
    if (end >= total) end = total - 1;
    return (start, end);
  }

  Future<void> _notFound(HttpRequest request) async {
    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  }

  String _contentTypeFor(String path) {
    switch (p.extension(path).toLowerCase()) {
      case '.html':
        return 'text/html; charset=utf-8';
      case '.js':
        return 'application/javascript';
      case '.css':
        return 'text/css';
      case '.json':
        return 'application/json';
      case '.mp4':
        return 'video/mp4';
      case '.mp3':
        return 'audio/mpeg';
      case '.png':
        return 'image/png';
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.svg':
        return 'image/svg+xml';
      default:
        return 'application/octet-stream';
    }
  }
}
