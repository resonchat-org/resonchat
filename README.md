<div align="center">

<img src="app/assets/icons/app_icon_192.png" width="96" height="96" alt="ResonChat logo">

# ResonChat

[![License: AGPL v3](https://img.shields.io/badge/license-GNU/AGPLv3-blue.svg)](https://www.gnu.org/licenses/agpl-3.0)
[![Build Status](https://github.com/resonchat-org/resonchat/actions/workflows/ci.yml/badge.svg)](https://github.com/resonchat-org/resonchat/actions)

English | [中文](README.zh.md)

</div>

ResonChat is a Flutter chat client for **XMPP and Matrix**. Keep accounts on both networks online and follow direct and group conversations in one inbox. Each conversation uses its own account. ResonChat does not bridge the two networks.

![ResonChat showing the inbox and an open conversation on desktop and mobile](app/assets/screenshots/overview.png)

**Developer preview** builds may introduce incompatible changes to local data. The experimental [PQ-OMEMO2 extension by monocles](https://codeberg.org/monocles/monocles_chat) for XMPP has not been independently audited. Avoid using it for highly sensitive conversations.

> [!CAUTION]
> **Avoid signing in to XMPP servers with anti-spam filters such as conversations.im.** Some servers misclassify traffic from preview builds as spam and may ban your account.

## Features

- **Messaging** · Search and translate individual messages, save drafts, reply, forward, follow threads and share photos, files and voice messages.
- **Calls** · Opt in under Settings → Privacy for one-to-one XMPP voice calls and MatrixRTC voice and video calls in direct messages and groups. WebRTC may bypass your proxy and reveal your IP address.
- **People and groups** · Find group chats in bookmarks, review invitations and verification requests together, and manage members using each network’s permissions.
- **XMPP** · Use rosters, MUC group chats, MAM history sync, Conversations-compatible OMEMO and experimental PQ-OMEMO with compatible devices.
- **Matrix** · Use encrypted rooms, verify devices, recover keys, browse public rooms, review join requests and organize rooms into Spaces.
- **Automation and networking** · Set up automatic replies for direct chats or configure a shared SOCKS5 proxy on native platforms.

## Install

Choose an asset from [GitHub Releases](https://github.com/resonchat-org/resonchat/releases).

- **Android** · Choose the arm64 or x86_64 APK for your device, or use Obtainium below.
- **Linux x86_64** · Install the `.deb` or `.rpm` package, or make the AppImage executable and run it. The AppImage uses system GTK 3, libsecret and GStreamer. The launcher shows missing runtime libraries in a dialog when possible. To bypass a missing FUSE runtime, run `./resonchat-*.AppImage --appimage-extract-and-run`.
- **Windows x86_64** · Run the `*-setup.exe` installer or open `*-portable.exe`, choose a folder and run `resonchat.exe` from that folder. Both use the same app data for the current Windows user.
- **macOS** · Choose arm64 for Apple silicon or x86_64 for Intel. The app in the DMG is unsigned.
- **Web** · Extract `*-wasm.tar.gz` to an HTTPS static site, keeping the directory structure intact.
- **iOS** · Build from source with Xcode. Releases do not include an iOS package.

### Android updates

[Obtainium](https://github.com/ImranR98/Obtainium) can install ResonChat from GitHub Releases and check for updates.

[![Get it on Obtainium](https://img.shields.io/badge/Get_it_on-Obtainium-3DDC84?logo=android&logoColor=white)](https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22org.resonchat.resonchat%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2Fresonchat-org%2Fresonchat%22%2C%22author%22%3A%22resonchat-org%22%2C%22name%22%3A%22ResonChat%22%2C%22additionalSettings%22%3A%22%7B%5C%22includePrereleases%5C%22%3Atrue%2C%5C%22fallbackToOlderReleases%5C%22%3Atrue%2C%5C%22autoApkFilterByArch%5C%22%3Atrue%2C%5C%22filterReleaseTitlesByRegEx%5C%22%3A%5C%22%5E%28Nightly%20%7Cnightly-%29%5C%22%2C%5C%22invertReleaseTitlesFilter%5C%22%3Atrue%7D%22%7D)

This configuration includes pre-releases but excludes nightly builds. Obtainium selects the APK for your device automatically.

<details>
<summary>The config the link adds, and how to add it by hand</summary>

```json
{"id":"org.resonchat.resonchat","url":"https://github.com/resonchat-org/resonchat","author":"resonchat-org","name":"ResonChat","additionalSettings":"{\"includePrereleases\":true,\"fallbackToOlderReleases\":true,\"autoApkFilterByArch\":true,\"filterReleaseTitlesByRegEx\":\"^(Nightly |nightly-)\",\"invertReleaseTitlesFilter\":true}"}
```

Adding `https://github.com/resonchat-org/resonchat` as an Obtainium source by hand, turning on **Include pre-releases** and **Auto-select by architecture**, and excluding release titles matching `^(Nightly |nightly-)` is equivalent.

</details>

Nightly pre-releases use `nightly-YYYYMMDD` tags, with `.2`, `.3`, etc. for same-day rebuilds. The arm64-only Android APK shares the stable app ID (`org.resonchat.resonchat`), so this button switches the existing ResonChat Obtainium entry to nightly releases instead of creating a duplicate entry with no icon:

[![Get nightly ResonChat on Obtainium](https://img.shields.io/badge/Get_Nightly_on-Obtainium-3DDC84?logo=android&logoColor=white)](https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22org.resonchat.resonchat%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2Fresonchat-org%2Fresonchat%22%2C%22author%22%3A%22resonchat-org%22%2C%22name%22%3A%22ResonChat%20Nightly%22%2C%22additionalSettings%22%3A%22%7B%5C%22includePrereleases%5C%22%3Atrue%2C%5C%22fallbackToOlderReleases%5C%22%3Atrue%2C%5C%22autoApkFilterByArch%5C%22%3Atrue%2C%5C%22filterReleaseTitlesByRegEx%5C%22%3A%5C%22%5E%28Nightly%20%7Cnightly-%29%5C%22%2C%5C%22sortMethodChoice%5C%22%3A%5C%22date%5C%22%7D%22%7D)

<details>
<summary>Nightly config the link adds</summary>

```json
{"id":"org.resonchat.resonchat","url":"https://github.com/resonchat-org/resonchat","author":"resonchat-org","name":"ResonChat Nightly","additionalSettings":"{\"includePrereleases\":true,\"fallbackToOlderReleases\":true,\"autoApkFilterByArch\":true,\"filterReleaseTitlesByRegEx\":\"^(Nightly |nightly-)\",\"sortMethodChoice\":\"date\"}"}
```

By hand, configure the existing Obtainium entry with **Filter release titles by regular expression** set to `^(Nightly |nightly-)`, with **Include pre-releases** and **Auto-select by architecture** enabled. Use the stable button above to switch the same entry back to stable releases.

</details>

Preview APKs use debug signing keys. Android rejects updates signed with a different key. **Uninstalling deletes local data.** Check that you can recover the keys and history you need first.

## Get started

1. Choose a protocol and enter your full XMPP JID (`alice@example.org`) or Matrix user ID (`@alice:example.org`). You can usually leave the host blank. Choose **Create account** if your server allows registration.
2. Start a direct chat from contacts or join a room by address. Add and enable another account in the account list to use both at once.
3. Check encryption in conversation details. On a new Matrix device, use the account page to verify the device and restore an existing key backup. For XMPP, check which encryption methods the other devices support.

Online translation services receive the original text of messages you select. If you enable auto-translation for a chat, the service also receives eligible incoming messages as you view them, including decrypted messages and older messages you scroll to.

## Development

Install the [platform prerequisites](docs/src/content/docs/development/index.mdx#prerequisites) and clone the repository with its submodules.

### Requirements

- [Flutter](https://docs.flutter.dev/get-started/install) stable (Dart 3.13.4+, see [`app/pubspec.yaml`](app/pubspec.yaml))
- Android: JDK 21 and the Android SDK (needed to run or package an APK)
- Rust via rustup and `protoc`. For Android or Web, run `./scripts/setup_rust.sh --android all` or `./scripts/setup_rust.sh --web` respectively.

### 1. Clone the repository and its submodules

```bash
git clone --recurse-submodules https://github.com/resonchat-org/resonchat
cd resonchat
./scripts/setup_rust.sh
```

### 2. Build and run the app

```bash
cd app
flutter pub get
python3 tool/generate_emoji.py  # Python 3.9+ (use python on Windows)
dart run build_runner build   # generates drift: database.g.dart, …
flutter run                   # with a device or emulator attached
```

## Further reading

- [Documentation](docs/README.md) · User guide, development and reference
- [Architecture](docs/src/content/docs/development/architecture.mdx) · [Messaging](docs/src/content/docs/development/messaging.mdx) · [Encryption](docs/src/content/docs/development/encryption.mdx)
- [Code reference](docs/src/content/docs/reference/code.mdx) · [Testing and releases](docs/src/content/docs/development/testing.mdx)

## License

ResonChat’s own code is licensed under [AGPL-3.0-or-later](LICENSE). See [dependency sources and third-party notices](docs/src/content/docs/reference/licensing.mdx#dependency-notices).
