# Throw

Cast any single macOS app window (with its own audio) to an Android TV on your local network with low latency.

## Architecture

- **macOS sender (`Sources/Throw`)**: Menu bar app using `ScreenCaptureKit` (window video + per-app audio), `VideoToolbox` (low-latency H.264, no B-frames, 60fps), and `Network.framework` (`NWBrowser` for Bonjour `_throw._tcp.` discovery + `TCP_NODELAY`).
- **Android TV receiver (`android-tv`)**: Full-screen native app using `MediaCodec` (hardware H.264 decoding directly to `SurfaceView`), `AudioTrack` (low-latency 48kHz stereo PCM), and `NsdManager` (`_throw._tcp.` advertisement on port `53210`).

## Install macOS app (one line)

```sh
curl -fsSL https://raw.githubusercontent.com/yukiyuriweb/Throw/main/install.sh | bash
```

This downloads the source, builds it on your Mac, installs it to `~/Applications/Throw.app` and launches it.
Run the same line again to update.

Requires macOS 26 or later on Apple Silicon and the Xcode Command Line Tools (`xcode-select --install`).
Grant **Screen Recording** permission to `Throw` in System Settings on first launch.

## Build & Install

### macOS app

```sh
./build.sh            # builds build/Throw.app
./build.sh --install  # also copies it to ~/Applications
```

Grant **Screen Recording** permission to `Throw` in System Settings on first launch.

### Android TV app

```sh
./android-tv/build-tv.sh                         # builds build/throw-tv.apk
./android-tv/build-tv.sh --install <TV_IP>:5555  # installs to Android TV via adb
```

## Usage

1. Launch **Throw** on Android TV. It advertises itself via mDNS and displays its IP address and port (`53210`).
2. Click the TV icon in the macOS menu bar, pick a window and your Android TV (auto-discovered or by IP), then click **TV に映す**.
3. Press Back on the TV remote or click **配信を停止** on macOS to stop.
