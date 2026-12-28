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

## Discord application and presence

The default iRPC application does not require registered image assets. Settings →
Discord Application optionally accepts a custom public application ID, name,
large/small image keys or HTTPS URLs, and fallback image. Save applies the
configuration; switching IDs disconnects the old SDK client and creates a new
one. Each application's OAuth session is kept separate. Legacy unscoped sessions
are used only with iRPC's original application. A new application must be
authorized separately; no client secret is requested. Configure the application
and mobile authorization in the [Discord Developer Portal](https://discord.com/developers/applications).

Settings → Rich Presence offers a **local preview**, not confirmation of a
published activity. It controls song, artist, album and custom activity text;
large/small image text; artwork visibility; timestamps; pause behavior; activity
type; buttons; and the minimum update interval. Song links use the current
MusicKit `Song.url` and are omitted when a direct HTTPS song URL is unavailable.
Discord says custom buttons are visible to other users rather than the account
publishing the activity.

The pinned native Discord SDK is version 1.0.0. Its header says the application
name is overwritten, and its binary contains a Playing-only validation message.
Playing is the default. Listening can be requested; if the SDK returns an
activity-type validation error, iRPC retries as Playing. The exact “Listening to
[artist]” header and a Discord-native listening progress bar are not guaranteed.
A newer SDK requires an application-authorized Developer Portal download and
compatibility testing; this project does not use self-bot credentials or modify
SDK binaries.

The previously reported `Unable to resolve small image asset: apple_music`
error came from a hardcoded key. It is no longer submitted by default. When an
SDK validation error identifies an invalid large or small image, iRPC excludes
the offending reference and retries through the normal throttle. If no image
remains, it sends text-only presence. Rejected references are cached for the
session to avoid repeating the same validation failure; Clear Artwork Cache
allows another attempt. The app cannot guarantee that Discord's image proxy will
render an otherwise valid URL.

For playing tracks, timestamps derive from MusicKit's position and duration,
including time spent waiting for throttling. On pause, the previous activity is
cleared; if paused presence is enabled, a replacement omits timestamps and shows
a static position. Unchanged playback is deduplicated. iOS may suspend the app
in the background, so continuous background updates are not guaranteed.

Diagnostics includes a toolbar Copy Logs action, filtered and individual log
copying, native sharing and TXT export, and a report with app/SDK versions,
connection state, activity preview, test outcomes and image inspection. Logs
are bounded to 500 entries. Known credential patterns, URLs, email addresses,
IP addresses, and long numeric identifiers are redacted; native request errors
also have the current track and artist replaced. Redaction is best effort, not a
proof that arbitrary text contains no personal information. Review reports
before sharing. The preview describes native SDK fields rather than wire JSON.

Artwork lookup is asynchronous and does not delay the first presence. The
fallback order is current album artwork, Apple Music catalog artwork, artist
artwork when available, the configured fallback, then text only. A custom large
image, when supplied, takes precedence. Successful and failed lookups are bounded
and cached; artist catalog errors are backed off for 15 minutes. Image inspection
reports HTTP response, decoding, dimensions and URL-cache state; it cannot verify
Discord rendering.

MusicKit's `MusicTokenRequestError` can reflect account, authorization, developer
token, or App ID configuration problems. The code cannot enable a developer
account service or generate a valid signing identity itself. Apple documents
that MusicKit is enabled under the App ID's **App Services**, rather than by
adding a `com.apple.developer.musickit` entitlement. Enable MusicKit there, use
a properly signed provisioning profile, sign in to Apple Music, and grant Music
access. MusicKit normally supplies the developer token automatically. See
[Apple's MusicKit documentation](https://developer.apple.com/documentation/musickit)
and [Apple DTS's entitlement explanation](https://developer.apple.com/forums/thread/784114).
An unsigned Codemagic IPA alone cannot validate those account and signing steps.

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
swiftc scripts/PresencePolicy.swift iRPC/Models/DiagnosticRedaction.swift iRPC/Models/DiscordApplicationConfiguration.swift tests/main.swift -o /tmp/irpc-policy-tests
/tmp/irpc-policy-tests
```
