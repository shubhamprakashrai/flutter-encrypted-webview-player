import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Handles downloading the player ZIP package, storing it on the device and
/// extracting its contents to local storage.
///
/// Storage layout (inside the app's private documents directory):
///   `<docs>/player.zip`      -> the downloaded archive
///   `<docs>/player_package/` -> the extracted contents (index.html, media/, config.json)
class PackageManager {
  PackageManager({Dio? dio}) : _dio = dio ?? Dio();

  static const String packageUrl = 'https://tech-lms.adurox.com/flutter/player.zip';

  final Dio _dio;

  Directory? _extractedDir;

  /// The directory where the package was extracted. Available after [prepare].
  Directory? get extractedDir => _extractedDir;

  /// Returns true when the package has already been downloaded and extracted,
  /// so we can skip the network call on subsequent launches.
  Future<bool> isExtracted() async {
    final dir = await _packageDir();
    return File(p.join(dir.path, 'index.html')).exists();
  }

  Future<Directory> _packageDir() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'player_package'));
  }

  Future<File> _zipFile() async {
    final docs = await getApplicationDocumentsDirectory();
    return File(p.join(docs.path, 'player.zip'));
  }

  /// Downloads (if needed) and extracts the package.
  ///
  /// [onStatus] reports human readable progress, [onProgress] reports the
  /// download fraction in the range 0.0 - 1.0 (or null when indeterminate).
  /// Pass [force] = true to re-download even if a copy already exists.
  Future<Directory> prepare({
    void Function(String message)? onStatus,
    void Function(double? fraction)? onProgress,
    bool force = false,
  }) async {
    final dir = await _packageDir();

    if (!force && await isExtracted()) {
      onStatus?.call('Package already available on device.');
      _extractedDir = dir;
      return dir;
    }

    final zip = await _zipFile();

    // 1. Download the archive to local storage.
    onStatus?.call('Downloading player package…');
    await _dio.download(
      packageUrl,
      zip.path,
      onReceiveProgress: (received, total) {
        if (total > 0) {
          onProgress?.call(received / total);
        } else {
          onProgress?.call(null);
        }
      },
    );
    onProgress?.call(null);

    // 2. Extract the archive to the package directory.
    onStatus?.call('Extracting package…');
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    await dir.create(recursive: true);

    final bytes = await zip.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);
    for (final entry in archive) {
      final outPath = p.join(dir.path, entry.name);
      if (entry.isFile) {
        final outFile = File(outPath);
        await outFile.create(recursive: true);
        await outFile.writeAsBytes(entry.content as List<int>);
      } else {
        await Directory(outPath).create(recursive: true);
      }
    }

    onStatus?.call('Package ready.');
    _extractedDir = dir;
    return dir;
  }
}
