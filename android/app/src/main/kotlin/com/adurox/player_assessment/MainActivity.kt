package com.adurox.player_assessment

import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import io.flutter.embedding.android.FlutterActivity

/**
 * Stops native WebView media the instant the app leaves the foreground.
 *
 * Why this is needed: the only thing that *reliably* and *instantly* stops HTML5
 * `<video>`/`<audio>` playback inside a WebView is running `pause()` on the media
 * elements. Doing that from Flutter's `didChangeAppLifecycleState` is too slow —
 * that callback can arrive ~2s after Home is pressed, leaving an audible tail.
 *
 * So we hook the Activity's own `onPause()` (the system calls it the moment the
 * app loses the foreground) and inject the JS pause directly into every WebView
 * found in the view tree. This pauses playback with no delay; the media position
 * does not advance while backgrounded.
 *
 * Note: we deliberately do NOT call `WebView.pauseTimers()`/`onPause()` here.
 * Those freeze the JS engine and would stop the queued pause script from ever
 * running — which is exactly what kept the audio playing in early attempts.
 */
class MainActivity : FlutterActivity() {

    companion object {
        private const val PAUSE_MEDIA_JS =
            "document.querySelectorAll('video,audio')" +
                ".forEach(function(m){try{m.pause();}catch(e){}});"
    }

    override fun onPause() {
        forEachWebView { it.evaluateJavascript(PAUSE_MEDIA_JS, null) }
        super.onPause()
    }

    private fun forEachWebView(action: (WebView) -> Unit) {
        val root = window?.decorView?.rootView ?: return
        walk(root, action)
    }

    private fun walk(view: View, action: (WebView) -> Unit) {
        if (view is WebView) {
            action(view)
            return
        }
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                walk(view.getChildAt(i), action)
            }
        }
    }
}
