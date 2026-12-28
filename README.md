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

2. On a Mac with Xcode, run `scripts/build-ios.sh` to resolve and patch the
   pinned Discord SDK before compiling. Configure signing in Xcode as needed
   to run on a device; the project signing settings are unchanged.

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

The app target requires iOS 17.6 or later. Run `scripts/build-ios.sh` on a Mac
with Xcode to build the same patched SDK used by Codemagic. Build settings can
be passed as script arguments. The script resolves the lockfile, checks the
DiscordSocialKit Git revision, and fails if the SDK source does not match the
patch. Codemagic runs the portable tests before invoking the same script and
packaging an unsigned IPA. A direct Xcode build needs the same patched package
checkout; the app's diagnostic activity tests depend on the patched wrapper.

## Rich Presence appearance

Settings → Rich Presence offers a Discord-style preview and controls for the
requested header source, album artwork, Apple Music logo, timestamps, paused
activity, and both links. Song links use the current MusicKit `Song.url`; the
Apple Music button is omitted when a direct HTTPS song URL is unavailable. The
Get iRPC button links to this repository. [Discord's documentation](https://docs.discord.com/developers/discord-social-sdk/development-guides/setting-rich-presence) says custom
buttons are visible to other users, not the account publishing the activity.

The pinned native Discord SDK is version 1.0.0. Its header says the application
name is overwritten, and its binary contains a Playing-only validation message.
Normal presence therefore uses Playing to avoid the previously observed request
failures. The requested artist/song name is passed through `SetName`, but this
SDK may replace it with the Discord application's registered name. Consequently
the exact “Listening to [artist]” header and a Discord-native listening progress
bar are **not guaranteed**. Discord's current documentation describes name
customization and more activity types, but those docs describe a newer SDK.
Upgrading requires an application-authorized SDK download from Discord's
Developer Portal, integration against its headers and binaries, and device
verification. The optional Listening comparison remains available in Diagnostics.

To display the Apple Music small image, upload an appropriately licensed,
Apple-provided icon (see [Apple's identity guidelines](https://marketing.services.apple/apple-music-identity-guidelines)) to the Discord application's Rich Presence Art Assets with
the key `apple_music`. The preview uses a generic note placeholder and does not
verify the portal asset. If the key is absent, Discord may omit the image or
reject the activity; turn off the logo in Settings while investigating.

For playing tracks, start and end timestamps are derived from MusicKit's current
position and duration, including time spent waiting for throttling. On pause,
the previous activity is cleared immediately; when paused presence is enabled,
a replacement omits timestamps and shows a static position in its state. When
paused presence is disabled, the activity stays cleared. Track changes and
seeks are coalesced behind the minimum send interval; unchanged playback no
longer causes periodic presence submissions. iOS can suspend the app in the
background, so resume and synchronization still require device verification.

The original `HTTP 0` label was misleading: zero is `HttpStatusCode_None`, and
the SDK only supplies HTTP status for HTTP errors. Diagnostics shows the native
error category, code, sanitized text, retryability and duration. Device callback
logs are required to establish the exact failure. Connected or Ready alone does
not prove an activity was accepted or displayed.

Diagnostics includes a toolbar Copy Logs action, filtered and individual log
copying, native sharing and TXT export, and a report with app/SDK versions,
connection state, activity preview, test outcomes and image inspection. Logs
are bounded to 500 entries. Known credential patterns, URLs, email addresses,
IP addresses, and long numeric identifiers are redacted; native request errors
also have the current track and artist replaced. Redaction is best effort, not a
proof that arbitrary text contains no personal information. Review reports
before sharing. The preview describes native SDK fields rather than wire JSON.

Artwork lookup is asynchronous and coalesced, and presence is sent without
waiting for a lookup. Only HTTPS URLs within the SDK's 256-byte asset limit are
submitted to Discord. Failed album image loads show a music-note fallback and
try a catalog alternative; the inspector can fetch and decode an image and
report its response, dimensions and local URL-cache state. It cannot verify
Discord's image proxy or display. Artist artwork is looked up through MusicKit catalog top results and matched by
artist name for the in-app player; missing or unauthorized artist artwork falls
back to a generic icon. Discord's optional small image uses the registered Apple
Music asset instead. Discord's application
icon and named assets depend on its developer portal configuration; no unverified
asset identifier is hard-coded. The bundled Discord logo has its own vector image
asset.

The wrapper serializes and deduplicates presence updates, retries retryable
failures with exponential backoff and the SDK's retry-after, and defers to the
SDK's reconnecting and rate-limit states. Playback and connection changes are
observed, with a one-second foreground playback sample for progress and seek
detection and a one-shot send throttle.
iOS may suspend the app in the background; it does not use silent audio to
remain active. Activity rendering, permissions, image proxy behavior and
background recovery require testing on a signed iOS device.

Portable checks:

```sh
python3 -m unittest discover -s tests -v
swiftc scripts/PresencePolicy.swift iRPC/Models/DiagnosticRedaction.swift tests/main.swift -o /tmp/irpc-policy-tests
/tmp/irpc-policy-tests
```
