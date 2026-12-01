# TorPlayer for iPhone and iPad

TorPlayer finds torrents, downloads them and plays the videos on your device. It is the iOS version of [TorPlayer for Android](https://github.com/sandeep1027/TorApp).

[Download the latest release](https://github.com/sandeep1027/TorPlayer-iOS/releases/latest) · iOS 16 or later · installed by sideloading, not from the App Store

It has these parts:

- **Home:** continue watching, saved searches, favourites and recent downloads.
- **Search:** the same public indexes as the Android app, with a best match, history and saved searches.
- **Downloads:** several torrents with libtorrent, from search results, magnet links or `.torrent` files, with a queue and a choice of files. Films and series can be watched while they download.
- **More sites:** 1337x and ext.to open in an in-app browser, where you pass any check yourself and pick a magnet link or torrent file.
- **Following:** watch rules and RSS feeds that add new matches while the app is open, and an episode calendar.
- **Online services, with your own keys:** TMDB posters and descriptions, OpenSubtitles search, TorBox and Real-Debrid.
- **Encrypted DNS** (optional) and transfer statistics.
- **Download rules:** VPN only, only while charging or at certain hours, sharing limits, extra trackers, notices and clean-up.
- **Player:** sleep timer, sound and subtitle delay, next episode, double tap to skip, lock screen controls, and picture in picture for MP4 and MOV.
- **Per download:** speed limits, order, trackers and peers; playing on another device on the same Wi-Fi.
- **Diagnostics:** the last crash report and the engine log, kept on the device.
- **Backup:** downloads, history, favourites, saved searches and settings, without the downloaded files.
- **Library:** finished videos grouped by show, with watch progress and favourites. Your own files can be opened from here.
- **Settings:** Wi-Fi only, speed limits, sharing after finishing.

MP4 and MOV open in Apple's player, MKV and other formats in VLC's. Downloads run while the app is open, or while a video keeps playing in the background.

The look uses soft cards with a floating tab bar. Also: dark, light and system themes, details beside search results on iPad, a player that turns sideways, picture sizes, swipes for brightness and volume, undo after removing, other players, an export folder and an update check.

Not on iPhone: an Apple TV version, and picture in picture for videos in VLC's player (MobileVLCKit 3.7.5 does not offer it; its 4.0 alpha does).

| Folder | Contents |
|---|---|
| `Core` | Search sources, magnet links, sorting and formatting in Swift, with tests (`swift test --package-path Core`) |
| `Sources` | The SwiftUI app |
| `Engine` | A C++ wrapper around [libtorrent](https://libtorrent.org) (BSD licence), built with Boost headers by `Engine/build.sh` on the build machine |
| `Vendor` | `fetch.sh` downloads VideoLAN's [MobileVLCKit](https://code.videolan.org/videolan/VLCKit) 3.7.5 (LGPL 2.1) on the build machine and checks it. It is linked as a separate framework |

## Install

1. Open a sideloading tool on Windows, such as Sideloadly or AltStore, from its official site.
2. Connect the iPhone and choose the `.ipa`.
3. Sign in with your Apple ID in that tool. The sign-in is never part of this repository. A spare Apple ID is a sensible choice.
4. On the iPhone, turn on Developer Mode (Settings, Privacy & Security) and trust the developer under Settings, General, VPN & Device Management.

With a free Apple ID the app normally stops opening after 7 days; install it again.

## Privacy and legal

- TorPlayer does not host or index content. It queries public indexes and joins the BitTorrent network directly from your device.
- **Downloading or sharing copyrighted material may be illegal where you live. You are responsible for what you download and share.**
- The sites you search see your requests, and other peers see your IP address.
- TorPlayer is not affiliated with the Tor Project and does not use the Tor network.

## Build

Pushing to `main`, or running **Build unsigned IPA** from the Actions tab, builds on GitHub's Mac and produces the artifact `TorPlayerTest-ipa`.

## Credits

Developed by [sandeep](https://github.com/sandeep1027).

- Inspired by [torlink](https://github.com/baairon/torlink) by baairon.
- Torrents by [libtorrent](https://libtorrent.org) (BSD licence) with [Boost](https://www.boost.org) (Boost Software Licence).
- Video by VideoLAN's [MobileVLCKit](https://code.videolan.org/videolan/VLCKit) (LGPL 2.1), linked as a separate framework.
- The licence texts are in the app under **Settings, Credits, Licences**.
- This product uses the TMDB API but is not endorsed or certified by TMDB.
