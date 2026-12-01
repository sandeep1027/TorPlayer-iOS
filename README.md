# TorPlayer iOS test

An early iOS version of [TorPlayer](https://github.com/sandeep1027/TorApp), built without a Mac or an Xcode download and installed by sideloading.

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

This product uses the TMDB API but is not endorsed or certified by TMDB.

| Folder | Contents |
|---|---|
| `Core` | Search sources, magnet links, sorting and formatting in Swift, with tests (`swift test --package-path Core`) |
| `Sources` | The SwiftUI app |
| `Engine` | A C++ wrapper around [libtorrent](https://libtorrent.org) (BSD licence), built with Boost headers by `Engine/build.sh` on the build machine |
| `Vendor` | `fetch.sh` downloads VideoLAN's [MobileVLCKit](https://code.videolan.org/videolan/VLCKit) 3.7.5 (LGPL 2.1) on the build machine and checks it. It is linked as a separate framework |

## Build

This folder is meant to be the root of its own GitHub repository. Pushing to `main`, or running **Build unsigned IPA** from the Actions tab, produces the artifact `TorPlayerTest-ipa`. Download it and unzip it to get `TorPlayerTest-unsigned.ipa`.

## Install

1. Open a sideloading tool on Windows, such as Sideloadly or AltStore, from its official site.
2. Connect the iPhone and choose the `.ipa`.
3. Sign in with your Apple ID in that tool. The sign-in is never part of this repository. A spare Apple ID is a sensible choice.
4. On the iPhone, turn on Developer Mode (Settings, Privacy & Security) and trust the developer under Settings, General, VPN & Device Management.

With a free Apple ID the app normally stops opening after 7 days; install it again.

## What to check

| Test | Expected |
|---|---|
| Search, then **Watch now** on a film with many seeders | It starts playing before the download finishes |
| Seek forward while it is still downloading | It waits, then carries on |
| Close the player and open the same video again | It resumes where it stopped |
| Finish a download | It appears in the Library |
| Turn on Wi-Fi only and leave Wi-Fi | Downloads wait |
| Tap a magnet link in Safari | TorPlayer asks before adding it |
