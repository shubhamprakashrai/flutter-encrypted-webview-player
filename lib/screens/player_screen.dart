import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// Hosts the extracted `index.html` inside a WebView and makes sure no
/// audio/video keeps playing once the user leaves it. The HTML is never
/// modified — everything is handled from the app (Flutter + a small native
/// hook).
///
/// Two cases are covered:
///   * App backgrounded (Home / app switcher / screen off): handled natively in
///     `MainActivity.onPause`, which injects a JS `pause()` the instant the app
///     loses the foreground (no audible tail). The lifecycle handler below also
///     pauses media as a cross-platform fallback (e.g. iOS).
///   * Navigating away from this screen (back button / dispose): the JS pause
///     runs here so playback stops immediately.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.serverUrl});

  /// Base URL of the local media server, e.g. http://127.0.0.1:54213
  final String serverUrl;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with WidgetsBindingObserver {
  late final WebViewController _controller;
  bool _loading = true;

  /// Pauses every media element currently in the DOM. Queried live so it also
  /// catches elements the modal creates on the fly.
  static const String _pauseAllMediaJs = '''
    document.querySelectorAll('video, audio').forEach(function (m) {
      try { m.pause(); } catch (e) {}
    });
  ''';

  /// Injected once after the page loads. The bundled `index.html` hides the
  /// media modal on close but does NOT pause the `<video>`/`<audio>` inside it,
  /// so audio keeps playing after the user closes the popup. We do not edit the
  /// HTML; instead we watch the modal from Flutter (via an injected
  /// MutationObserver) and pause all media the moment it stops being "open".
  static const String _modalCloseHookJs = '''
    (function () {
      var modal = document.getElementById('mediaModal');
      if (!modal || modal.__pauseHooked) return;
      modal.__pauseHooked = true;
      function pauseAll() {
        document.querySelectorAll('video, audio').forEach(function (m) {
          try { m.pause(); } catch (e) {}
        });
      }
      new MutationObserver(function () {
        if (!modal.classList.contains('open')) pauseAll();
      }).observe(modal, { attributes: true, attributeFilter: ['class', 'aria-hidden'] });
    })();
  ''';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _controller = WebViewController.fromPlatformCreationParams(
      const PlatformWebViewControllerCreationParams(),
    )
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) => setState(() => _loading = true),
          onPageFinished: (_) {
            setState(() => _loading = false);
            _injectModalCloseHook();
          },
        ),
      )
      ..loadRequest(Uri.parse('${widget.serverUrl}/index.html'));

    // Allow the modal's autoplay to work without a user gesture (Android).
    final platform = _controller.platform;
    if (platform is AndroidWebViewController) {
      platform.setMediaPlaybackRequiresUserGesture(false);
    }
  }

  @override
  void dispose() {
    // Screen is being destroyed (e.g. user navigated back) — stop any media.
    _pauseMedia();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Cross-platform fallback: pause when leaving the foreground. On Android the
    // native onPause hook already does this instantly; this covers other cases.
    if (state != AppLifecycleState.resumed) {
      _pauseMedia();
    }
  }

  Future<void> _pauseMedia() async {
    try {
      await _controller.runJavaScript(_pauseAllMediaJs);
    } catch (_) {
      // Controller may not be ready yet; safe to ignore.
    }
  }

  /// Wires up the in-page hook that pauses media when the modal popup is closed.
  Future<void> _injectModalCloseHook() async {
    try {
      await _controller.runJavaScript(_modalCloseHookJs);
    } catch (_) {
      // Page not ready; will be re-injected on the next onPageFinished.
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) => _pauseMedia(),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('HostPort Player'),
          actions: [
            IconButton(
              tooltip: 'Reload',
              icon: const Icon(Icons.refresh),
              onPressed: () => _controller.reload(),
            ),
          ],
        ),
        body: Stack(
          children: [
            WebViewWidget(controller: _controller),
            if (_loading) const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }
}
