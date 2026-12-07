# SmartTube for Mac

A native **SwiftUI YouTube client for macOS**, with a desktop-friendly interface, two built-in playback engines, channel discovery, subtitles, and extensive customization.

This repository is a Mac-focused fork of [SmartTubeIOS](https://github.com/milika/SmartTubeIOS), inspired by the original [SmartTube for Android](https://github.com/yuliskov/SmartTube). The shared project also contains iPhone, iPad, and Apple TV targets.

**[Download for Mac](https://github.com/kitrewkihbv-hub/SmartTubeForMac/releases/latest)** · **[Report a bug](https://github.com/kitrewkihbv-hub/SmartTubeForMac/issues)** · **[Build workflow](https://github.com/kitrewkihbv-hub/SmartTubeForMac/actions/workflows/macos-release.yml)**

> Requires **macOS 14 (Sonoma) or later**. The macOS release script builds a Universal app for Apple silicon and Intel by default. This is an independent project, not an official YouTube or Google app.

## Install on macOS

1. Download **`SmartTube-macOS.dmg`** from the [latest release](https://github.com/kitrewkihbv-hub/SmartTubeForMac/releases/latest).
2. Open the disk image and drag **SmartTube** into **Applications**.
3. To update, **quit SmartTube first**, then replace the existing app in Applications.
4. Open SmartTube from Applications.

Prefer a ZIP? Download **`SmartTube-macOS.app.zip`**, extract it, and move `SmartTube.app` into Applications.

### First launch and security

Direct-download builds are **ad-hoc signed**, not Developer ID notarized. macOS may warn about the app. Only proceed if you trust the source; use **System Settings → Privacy & Security → Open Anyway** when available.

The release also includes `SHA256SUMS.txt`. To compare a downloaded file with its published checksum:

```bash
shasum -a 256 ~/Downloads/SmartTube-macOS.dmg
```

A matching checksum checks file integrity; it does not replace publisher verification or notarization.

## Mac features

### Two built-in players

| Engine | What it offers |
|---|---|
| **Google Player (Direct)** | Native AVPlayer-based playback with custom controls, quality selection, subtitles, and transcript search. Despite the name, this is not a Chrome window. |
| **IFrame Player (YouTube Embed)** | YouTube's embedded web player, hosted inside the app. Availability depends on YouTube's embedding and sign-in restrictions. |

Use the player-engine menu to switch engines. **Save Selected** remembers the selected engine, and **Use Next One if Buffers** enables automatic switching when supported by the failure/timeout path. Switching engines cannot guarantee playback of a video YouTube has blocked.

- In-window cinema/fullscreen layout for an expanded video view
- Previous and next video controls
- Mini-player and Picture-in-Picture options
- Playback speed and quality controls, depending on the video and engine
- macOS Now Playing integration and playback controls
- Optional prevention of display sleep during active playback
- Open videos or compatible direct streams in a browser or configured external player
- Local playback of downloaded videos

### Subtitles and transcripts

The direct player includes:

- YouTube caption-track selection when tracks are available
- Subtitle font-size, text-color, and background customization
- Two-line rolling subtitles with per-word timing where YouTube supplies it
- A searchable **Transcript & Search** panel

Caption availability and timing vary by video. Automatically generated captions may not have accurate word-level timestamps.

### Search and channel discovery

- Separate **Videos** and **Channels** search tabs; Videos is selected by default
- Matching channels ordered by approximate subscriber popularity from the returned results
- Channel avatars and names on feed cards provide channel navigation
- Owner-metadata lookup when a feed card omits its channel ID, with an error if it cannot be resolved
- Search filters, suggestions, and history
- Home, subscriptions, Shorts, playlists, history, and library views

Subscriber counts are abbreviated display values, so channel ordering is approximate—not an exhaustive ranking of every YouTube channel.

### Make it yours

- Themes and accent colors
- Morphe background presets and custom wallpaper images
- Background dimming and blur
- Feed layout and visibility options
- Player preferences and subtitle styling

### More from the shared project

Availability differs by platform, selected engine, account, and video:

- **SponsorBlock** category controls and community-based segment skipping
- **DeArrow** community titles and thumbnails
- Google sign-in using YouTube's TV device-code flow
- Local subscriptions without a Google account
- RSS channel feeds, watch state, and queue support
- Video downloads, comments, and Like / Dislike support
- Audio-track and caption selection on supported playback paths

Direct playback avoids YouTube's embedded advertising UI; the IFrame engine uses YouTube's own player and may show ads. SponsorBlock depends on community submissions and does not remove every sponsored segment.

## Account-token storage on macOS

The current source uses macOS Keychain for active-session tokens and saved accounts.
On first access, credentials from older Base64 JSON vault files are copied to Keychain.
The legacy file is removed only after every entry has a readable Keychain copy;
failed migration leaves the original file in place for a later retry, and new tokens
are never written back to that file. Keychain may prompt for access with ad-hoc-signed builds.
If access is denied, saved accounts may appear unavailable until access is allowed.
Deleting the live legacy file does not erase copies in backups or snapshots.

This protects storage, not every use of a token: logging, browser cookies, network
handling, and the trustworthiness of downloaded builds remain separate security concerns.

## Troubleshooting

### “Sign in to confirm you're not a bot”

This message comes from YouTube. The app detects supported sign-in/error overlays and can try another playback engine, but **both engines may fail**. Signing into the app does not guarantee that YouTube's embedded player has a usable web session.

Try switching engines manually, opening the video in your browser, or retrying later. Automatic fallback is bounded to avoid repeatedly switching back to a blocked embed. Never share account tokens, cookies, or sign-in codes in a bug report.

### Fullscreen is black or the layout overlaps

Install the latest build and fully quit the previous app before replacing it. Recent changes constrain wallpaper and page content below the search header and harden the embedded player's layout handoff.

If the problem returns, include a screenshot, window size, selected player engine, background setting, and the steps that triggered it. A successful CI build and startup test do **not** establish that every visual interaction works on every Mac.

### A channel does not open

Some feed responses omit channel links. The app tries to resolve the owner from video metadata; network failures or missing YouTube metadata can still prevent navigation. Include whether you clicked the avatar or channel name and whether it happened on Home or in Search.

### Playback quality or captions differ between videos

Available formats depend on YouTube, the video, authentication, and the active engine. A format supported by the underlying project is not a guarantee that every video can play at that resolution.

## Screenshots

These images are inherited from the shared project and illustrate its interface; they are **not current macOS screenshots**.

<table>
  <tr>
    <td><img src="docs/screenshots/home.png" width="160" alt="Shared project home feed"/></td>
    <td><img src="docs/screenshots/subscriptions.png" width="160" alt="Shared project subscriptions"/></td>
    <td><img src="docs/screenshots/player.png" width="160" alt="Shared project player"/></td>
    <td><img src="docs/screenshots/player-menu.png" width="160" alt="Shared project player menu"/></td>
    <td><img src="docs/screenshots/settings.png" width="160" alt="Shared project settings"/></td>
  </tr>
</table>

## Build from source

### Native macOS release

You need a Mac, Xcode with its command-line tools selected, and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The release script is designed for Xcode 16 and Xcode 26+, stages a dedicated native macOS project, and signs the result ad hoc without an Apple Developer certificate.

```bash
git clone https://github.com/kitrewkihbv-hub/SmartTubeForMac.git
cd SmartTubeForMac
brew install xcodegen
./scripts/build-macos-release.sh
```

The output goes into `releases/`:

```text
SmartTube-macOS.app.zip
SmartTube-macOS.dmg
SHA256SUMS.txt
```

Optional build settings:

```bash
# Apple silicon only; default is "arm64 x86_64".
SMARTTUBE_ARCHS="arm64" ./scripts/build-macos-release.sh

# Reuse build products to speed up subsequent builds.
SMARTTUBE_DERIVED_DATA="$HOME/SmartTubeDerivedData" ./scripts/build-macos-release.sh
```

The [macOS release workflow](.github/workflows/macos-release.yml) runs selected core unit tests, builds the ZIP and DMG, checks that the app stays running for five seconds, then uploads artifacts and updates release assets. This is a startup smoke test, not a full UI or playback test.

### Shared Apple-platform workspace

```bash
open SmartTube.xcworkspace
```

The shared targets require iOS/iPadOS 17+, tvOS 17+, or macOS 14+, as applicable. The package uses Swift tools version 6.0; the macOS release script stages Swift 5 language-mode compatibility settings without rewriting the source package.

For device signing or your own Firebase configuration, use `SmartTubeApp/Config/Secrets.xcconfig.example` as a template for a local `Secrets.xcconfig`. Keep team identifiers and Firebase configuration local; do not commit secrets or credentials. See the target settings for the signing requirements of the platform you are building.

## Project layout

```text
SmartTubeIOS/           Swift package: shared core services, models, and SwiftUI views
SmartTubeApp/           App entry point, Xcode project, assets, and platform configuration
SmartTube.xcworkspace/  Shared Xcode workspace
scripts/               Native macOS release packaging and supporting checks
.github/workflows/     Build, test, and release automation
docs/screenshots/      Shared-project screenshots
```

## Contributing and bug reports

Issues and pull requests are welcome. Before reporting a bug, check the latest release and include:

- macOS version and Mac model / chip
- Build commit or Actions run, if known (release assets can be updated under the same version)
- Active player engine for playback problems
- Reproduction steps, expected behavior, and actual behavior
- Screenshots or relevant logs with personal information removed

See the [pull request checklist](.github/PULL_REQUEST_TEMPLATE.md). Never include `Secrets.xcconfig`, `GoogleService-Info.plist`, tokens, cookies, or account credentials in a report or PR.

## Credits and license

- [SmartTubeIOS](https://github.com/milika/SmartTubeIOS) — the upstream Apple-platform project
- [SmartTube](https://github.com/yuliskov/SmartTube) — the original Android project and inspiration
- [SponsorBlock](https://sponsor.ajay.app/) and [DeArrow](https://dearrow.ajay.app/) — community-driven integrations

To support the upstream developer, see their [Ko-fi](https://ko-fi.com/milikadelic).

See [CHANGELOG.md](CHANGELOG.md) for the existing version history and the [commit history](https://github.com/kitrewkihbv-hub/SmartTubeForMac/commits/arena/bcd0e68f-smarttubeformac) for subsequent fork changes.

Licensed under [GPL-3.0](LICENSE).
