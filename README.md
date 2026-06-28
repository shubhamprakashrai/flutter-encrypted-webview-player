# Flutter Player Assessment

A Flutter application that downloads a packaged HTML player, stores and extracts
it to device storage, renders it in a WebView, plays **encrypted** media by
decrypting it at runtime, and guarantees that **no audio/video keeps playing in
the background**.

All four assessment requirements are implemented **in Flutter / native app code
only** — the bundled `index.html` is never modified.

---

## 1. What the app does (end to end)

1. **Download** `https://tech-lms.adurox.com/flutter/player.zip` to local storage
   (with a live progress bar).
2. **Extract** the ZIP into the app's private documents directory.
3. **Read `config.json`** to learn the AES key/IV and which media file is
   encrypted.
4. **Start a tiny local HTTP server** that serves the extracted package to a
   WebView, decrypting the encrypted media on the fly.
5. **Open the player** (`index.html`) in a WebView.
6. **Stop all media** the instant the app is backgrounded or the screen is left.

---

## 2. Storage location

Everything lives in the app's **private documents directory**
(`getApplicationDocumentsDirectory()`), so nothing is world-readable:

```
<app documents>/
├── player.zip              # the downloaded archive
└── player_package/         # the extracted package
    ├── index.html
    ├── config.json
    └── media/
        ├── audio/hostport.mp3
        └── video/
            ├── video1.mp4   # plain
            └── video2.mp4   # AES-256-CBC encrypted (stays encrypted on disk)
```

On Android this resolves to
`/data/data/com.adurox.player_assessment/app_flutter/`.

The encrypted file **stays encrypted on disk for its entire lifetime** — it is
only ever decrypted into memory while it is being streamed to the player.

Code: [`lib/services/package_manager.dart`](lib/services/package_manager.dart)
(`dio` for the download, `archive` for the unzip). If the package is already
present, the download is skipped; `Re-download package` forces a fresh copy.

---

## 3. WebView integration

The player is loaded from a **local HTTP server** rather than `file://`, because
serving over HTTP gives correct MIME types and proper HTTP **Range** support
(needed for `<video>` seeking), and lets us transparently decrypt media.

- [`lib/services/local_media_server.dart`](lib/services/local_media_server.dart)
  binds a `dart:io` `HttpServer` to `127.0.0.1` on a random free port and serves
  the extracted directory. It supports `Range` requests and sets the right
  `Content-Type` per file.
- [`lib/screens/player_screen.dart`](lib/screens/player_screen.dart) loads
  `http://127.0.0.1:<port>/index.html` with `webview_flutter`.
  `setMediaPlaybackRequiresUserGesture(false)` lets the modal autoplay.
- Android is allowed to make cleartext requests **only to `127.0.0.1`/`localhost`**
  via [`network_security_config.xml`](android/app/src/main/res/xml/network_security_config.xml);
  the ZIP download still uses HTTPS.

Because the server serves the package exactly as the HTML expects
(`media/video/video2.mp4`, …), **`index.html` did not need any changes**.

---

## 4. Encrypted media handling

`config.json` describes the encryption:

```json
{
  "aes": {
    "algorithm": "aes-256-cbc",
    "key": "7d4c2a8f…(64 hex chars = 32 bytes / 256-bit)",
    "iv":  "1a2b3c4d…(32 hex chars = 16 bytes)"
  },
  "encrypted_media": ["media/video/video2.mp4"]
}
```

Flow ([`lib/services/media_decryptor.dart`](lib/services/media_decryptor.dart)):

1. Parse `config.json`; build an AES-256-CBC decryptor from the hex key/IV
   (`encrypt` / `pointycastle`, PKCS7 padding — matches OpenSSL).
2. When the WebView requests a path listed in `encrypted_media`, the local
   server reads the **ciphertext from disk**, decrypts it **into memory**, caches
   the plaintext for the session, and streams it back as `video/mp4` with Range
   support.
3. The decrypted bytes are **never written to disk** — playback works while the
   stored file remains fully encrypted.

So `video2.mp4` (random ciphertext on disk) plays correctly inside the app, while
`video1.mp4` (plain) and `hostport.mp3` are served directly.

---

## 5. Stopping background playback (Flutter/native only)

Requirement: audio/video must **not** keep playing when the user navigates to
another page/screen or backgrounds the app. The HTML's own modal does not pause
media on close, so this is solved entirely from app code.

Three paths:

- **App backgrounded (Home / app switcher / screen off)** — handled in
  [`MainActivity.kt`](android/app/src/main/kotlin/com/adurox/player_assessment/MainActivity.kt).
  The system calls `Activity.onPause()` the *instant* the app loses the
  foreground, so we hook it and inject a JS `pause()` into every WebView found in
  the view tree. This stops playback immediately.
- **Closing the media popup (modal X / tap-outside / Esc)** — the bundled HTML
  only *hides* the modal on close; it never pauses the `<video>`/`<audio>`, so
  audio kept playing after the popup was dismissed. Without touching the HTML,
  `PlayerScreen` injects a `MutationObserver` (in `_modalCloseHookJs`, wired up on
  `onPageFinished`) that watches the modal element and pauses all media the moment
  it stops being "open".
- **Leaving the player screen (back button / dispose)** — `PlayerScreen` runs a
  JS `pause()` from `dispose()` / `PopScope`. A `WidgetsBindingObserver` lifecycle
  handler also pauses media as a cross-platform fallback (e.g. iOS).

### Why not just use Flutter's lifecycle callback?

`didChangeAppLifecycleState` can arrive up to ~2 s after Home is pressed, which
left an audible "tail" of background audio in testing. Hooking the native
`Activity.onPause()` removes that delay. We deliberately do **not** call
`WebView.pauseTimers()`/`onPause()` before the JS runs — those freeze the JS
engine and would stop the pause script from executing.

### Verified

Both cases were verified by watching the video's `currentTime` (the ground truth
for "is it actually playing"), since Android's `dumpsys audio` keeps the audio
stream "started" even when the element is paused.

Backgrounding for 4 s, then resuming:

```
onPause:  video.currentTime = 2.243135   (Home pressed)
onResume: video.currentTime = 2.243135   (4 s later — did not advance)
```

Closing the popup while the video plays:

```
35.93  paused=false   (playing)
36.25  paused=true     (X tapped — paused instantly)
36.25  paused=true     (still frozen 5 s later — no background audio)
```

The media position does not advance in either case — playback is genuinely
stopped, not merely muted.

---

## 6. Project layout

```
lib/
├── main.dart                       # Home screen: download → prepare → open
├── screens/
│   └── player_screen.dart          # WebView + background-stop
└── services/
    ├── package_manager.dart        # download + extract
    ├── media_decryptor.dart        # config.json + AES-256-CBC
    └── local_media_server.dart     # localhost server + runtime decryption + Range
android/app/src/main/kotlin/.../MainActivity.kt   # native onPause media stop
```

Key packages: `dio`, `archive`, `path_provider`, `webview_flutter`, `encrypt`.

---

## 7. Build & run

```bash
flutter pub get

# Run on a connected device / emulator
flutter run

# Build the release APK (output: build/app/outputs/flutter-apk/app-release.apk)
flutter build apk --release
```

In the app: tap **Download & Prepare** (downloads + extracts + starts the
server), then **Open Player**. On page 1, **Video encrypted** plays the
runtime-decrypted `video2.mp4`.

Requires the `INTERNET` permission (declared) for the one-time package download.
