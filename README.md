# TorPlayer iOS test

A small app to check that an iOS build can be made without a Mac or an Xcode download, installed on your iPhone, and used to play your own videos. It has no search or torrent features.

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
| The app opens and shows your iOS version | Yes |
| Play an `.mp4` file from the Files app, with sound | Yes |
| Play an `.mkv` file | Probably "cannot play", which means a third-party player is needed |
| Turn the phone sideways | The layout follows |
