#!/bin/bash
# Fetches VideoLAN's player library for iOS, MobileVLCKit (LGPL 2.1), as published at
# https://code.videolan.org/videolan/VLCKit. The address and checksum are those of its
# CocoaPods specification.
set -euo pipefail
cd "$(dirname "$0")"

url=https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-3.7.5-a213fd11-6de05adc.tar.xz
sha256=a76f7a6cfcde4209b56f943e6e18400659d8a7a93ff482f8b1d059468d11e6be

rm -rf work MobileVLCKit.xcframework
mkdir work
curl -fsSL --retry 3 -o work/vlc.tar.xz "$url"
echo "$sha256  work/vlc.tar.xz" | shasum -a 256 -c -
tar -xJf work/vlc.tar.xz -C work
found=$(find work -type d -name MobileVLCKit.xcframework | head -n 1)
if [ -z "$found" ]; then
    echo "error: MobileVLCKit.xcframework is not in the archive"
    exit 1
fi
mv "$found" .
# Its licence goes into the app too, kept inside the folder that is cached.
licence=$(find work -iname 'COPYING*' -type f | head -n 1)
if [ -z "$licence" ]; then
    echo "error: the archive has no licence file"
    exit 1
fi
cp "$licence" MobileVLCKit.xcframework/MobileVLCKit.txt
rm -rf work

for binary in MobileVLCKit.xcframework/ios-*/MobileVLCKit.framework/MobileVLCKit; do
    file "$binary"
    du -h "$binary"
done
