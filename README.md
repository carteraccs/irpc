# 🎧 iRPC — Imagine an RPC

**iRPC** is a lightweight application that bridges Apple Music with Discord Rich Presence, allowing you to share your current track, album, and artist live on Discord — beautifully and automatically.

---

## ✨ Features

- 🎶 Displays your current Apple Music track on Discord in real-time.
- ⚡ Minimal resource usage with iOS-native design.
- 📱 iOS app built with the Discord Social SDK for advanced Rich Presence management.
- 🍏 Designed with Swift and SwiftUI for a smooth and native experience.

---

## 🖼 Preview

![iRPC Mobile App Preview](https://stabenow.dev/iRPC/iRPC_Mobile_Preview.png)

---

## 🚀 Getting Started

### Requirements

- **iOS**: iOS 17.6+ and a Discord account.

### Installation

#### iOS

1. Clone the repository:

   ```bash
   git clone https://github.com/carteraccs/irpc.git
   cd irpc
   ```

2. Open the `iRPC Mobile` project in Xcode:

   ```bash
   open iRPC.xcodeproj
   ```

3. Build and run the app on your iOS device.

---

## 🛠 Technical Details

- Built with Swift and SwiftUI for a modern and efficient user interface.
- Uses `NowPlayingKit` and `DiscordSocialKit` to integrate Apple Music and Discord seamlessly.
- Robust state management powered by `ModelContainer` for CloudKit synchronization.
- Debugging tools for tracking connection status and playback details.

---

## 🧑‍💻 Contributing

We welcome contributions! Follow these steps to get started:

1. Fork the repository.
2. Create your feature branch:

   ```bash
   git checkout -b feature/AmazingFeature
   ```

3. Commit your changes:

   ```bash
   git commit -m 'Add some AmazingFeature'
   ```

4. Push to the branch:

   ```bash
   git push origin feature/AmazingFeature
   ```

5. Open a pull request.

---

## 📄 License

This project is licensed under the Apache License 2.0 — see the [LICENSE](LICENSE) file for details.

---

## ❤️ Acknowledgments

- Built with love by [@thehairy](https://github.com/thehairy) and [@castdrian](https://github.com/castdrian).
- Special thanks to the Discord and Apple Music developer communities.

## Build and diagnostics

The app target requires iOS 17.6 or later. To build the same patched SDK used
by Codemagic, run `scripts/build-ios.sh` on a Mac with Xcode installed. Pass
Xcode build settings to the script as arguments. Codemagic runs the portable
policy and patch tests before invoking the same script and packaging an unsigned
IPA. The script resolves the pinned package, applies a version-checked patch, and
builds using the same checkout. Running Xcode directly without first resolving
and patching its own package checkout uses the upstream wrapper instead.
Signing settings in the project are unchanged.

Settings → Diagnostics provides searchable, bounded in-memory logs; authentication,
connection and playback state; a sanitized representation of the last submitted
activity; SDK response timing and result counters; resident memory and process CPU average; app state;
and refresh, reconnect, test, cache clearing and report-sharing controls. The
SDK sends a native activity object, so the JSON shown is a representation, not a
wire capture. Track text and artwork URLs are redacted from that representation
and reports; live playback metadata is displayed separately. The app does not
collect raw SDK log messages, token values, response bodies or error details in
its diagnostic report. Separate network latency is not exposed by the current integration. Logs and counters reset when the app exits.

The patched wrapper uses Listening activities, serializes presence submissions,
deduplicates unchanged playback, and retries retryable failures with exponential
backoff and the SDK's retry-after delay. It waits for the SDK's own reconnecting
and rate-limit states before retrying a terminal disconnect. Playback changes and
connection state are observed; a one-second playback sample remains for progress
and seek detection. Artwork lookup is nonblocking, coalesced and bounded. These
behaviors and actual Discord rendering still need validation on an iOS device;
an accepted request does not guarantee visibility on every Discord client.

The app does not use silent audio or notifications to keep itself alive. iOS may
suspend it in the background, so updates and retries cannot be guaranteed until it
resumes. Playback, authorization, network interruptions, background suspension,
Discord account privacy settings and activity rendering should be tested on a
signed device after the remote build succeeds.

To run the portable checks locally:

```sh
python3 -m unittest discover -s tests -v
swiftc scripts/PresencePolicy.swift tests/main.swift -o /tmp/irpc-policy-tests
/tmp/irpc-policy-tests
```
