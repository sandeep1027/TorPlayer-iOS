# TorPlayer iOS test

An early iOS version of [TorPlayer](https://github.com/sandeep1027/TorApp), built without a Mac or an Xcode download and installed by sideloading.

It searches the same public indexes as the Android app, downloads torrents with libtorrent, and plays videos: MP4 and MOV in Apple's player, MKV and other formats in VLC's. Downloads only run while the app is open. Streaming while downloading is not there yet.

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
| Search shows recent releases, and a typed search finds results | Yes |
| The Play tab shows your iOS version | Yes |
| Play an `.mp4` file from the Files app, with sound | Yes |
| Play an `.mkv` file, with sound and subtitles | Yes |
| Turn the phone sideways | The layout follows |
