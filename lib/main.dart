import 'package:flutter/material.dart';

import 'screens/player_screen.dart';
import 'services/local_media_server.dart';
import 'services/media_decryptor.dart';
import 'services/package_manager.dart';

void main() {
  runApp(const PlayerApp());
}

class PlayerApp extends StatelessWidget {
  const PlayerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter Player Assessment',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF5EEAD4),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final PackageManager _packageManager = PackageManager();
  LocalMediaServer? _server;

  String _status = 'Tap below to download and prepare the player package.';
  double? _progress;
  bool _busy = false;
  bool _ready = false;

  @override
  void dispose() {
    _server?.stop();
    super.dispose();
  }

  Future<void> _prepare({bool force = false}) async {
    setState(() {
      _busy = true;
      _ready = false;
      _progress = null;
    });

    try {
      // 1. Download + extract the package to local storage.
      final dir = await _packageManager.prepare(
        force: force,
        onStatus: (msg) => setState(() => _status = msg),
        onProgress: (frac) => setState(() => _progress = frac),
      );

      // 2. Read config.json and build the runtime decryptor.
      setState(() => _status = 'Reading config.json…');
      final decryptor = await MediaDecryptor.fromPackage(dir);

      // 3. Start the local server that serves files and decrypts on the fly.
      setState(() => _status = 'Starting local media server…');
      await _server?.stop();
      _server = LocalMediaServer(rootDir: dir, decryptor: decryptor);
      await _server!.start();

      setState(() {
        _status = 'Ready. Server running at ${_server!.baseUrl}';
        _ready = true;
      });
    } catch (e) {
      setState(() => _status = 'Error: $e');
    } finally {
      setState(() {
        _busy = false;
        _progress = null;
      });
    }
  }

  void _openPlayer() {
    final server = _server;
    if (server == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(serverUrl: server.baseUrl),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Flutter Player Assessment')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.menu_book_rounded,
                  size: 72, color: Color(0xFF5EEAD4)),
              const SizedBox(height: 24),
              Text(
                _status,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: 24),
              if (_busy)
                Column(
                  children: [
                    LinearProgressIndicator(value: _progress),
                    const SizedBox(height: 8),
                    if (_progress != null)
                      Text('${(_progress! * 100).toStringAsFixed(0)} %'),
                  ],
                ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _busy ? null : () => _prepare(),
                icon: const Icon(Icons.download),
                label: const Text('Download & Prepare'),
              ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: (_ready && !_busy) ? _openPlayer : null,
                icon: const Icon(Icons.play_circle_fill),
                label: const Text('Open Player'),
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: _busy ? null : () => _prepare(force: true),
                icon: const Icon(Icons.refresh),
                label: const Text('Re-download package'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
