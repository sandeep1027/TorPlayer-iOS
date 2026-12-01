#!/bin/bash
# Builds libtorrent and the wrapper for iPhone into Engine/lib/libTorrentEngine.a.
# With PLATFORM=mac, builds for the Mac into Engine/lib/mac, with the test seeder.
# Runs on a Mac. Both downloads are official releases, checked against pinned hashes.
set -euo pipefail
cd "$(dirname "$0")"

LIBTORRENT=2.0.15
LIBTORRENT_SHA=5e2e79129823b7ea48721164c32b5aaf83d3fd733b5502100f6705b29f27bb02
BOOST=1.92.0
BOOST_SHA=ea7b982002cc9dfbe59b0b217b206f470dc75f3de0bb2973d844118934d82411

mkdir -p work lib
fetch() { # url file hash
    curl -fsSL --retry 3 -o "work/$2" "$1"
    echo "$3  work/$2" | shasum -a 256 -c -
    tar -xf "work/$2" -C work
}
fetch "https://github.com/arvidn/libtorrent/releases/download/v$LIBTORRENT/libtorrent-rasterbar-$LIBTORRENT.tar.gz" \
    libtorrent.tar.gz "$LIBTORRENT_SHA"
fetch "https://github.com/boostorg/boost/releases/download/boost-$BOOST/boost-$BOOST-b2-nodocs.tar.xz" \
    boost.tar.xz "$BOOST_SHA"

BOOST_DIR="$PWD/work/boost-$BOOST"
test -f "$BOOST_DIR/boost/version.hpp"
# Their licences go into the app, beside the code built from them.
cp "work/libtorrent-rasterbar-$LIBTORRENT/LICENSE" lib/libtorrent.txt
cp "$BOOST_DIR/LICENSE_1_0.txt" lib/boost.txt

if [ "${PLATFORM:-ios}" = mac ]; then
    build=work/build-mac
    output=lib/mac
    platform=(-DSEEDER_SOURCE="$PWD/../Checks/seeder.cpp")
else
    build=work/build
    output=lib
    platform=(
        -DCMAKE_SYSTEM_NAME=iOS
        -DCMAKE_OSX_SYSROOT=iphoneos
        -DCMAKE_OSX_ARCHITECTURES=arm64
        -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0
        -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY
    )
fi
mkdir -p "$output"

# Without an encryption library, libtorrent uses its own hashing; peer
# encryption and https trackers are left out for now.
cmake -S . -B "$build"     "${platform[@]}"     -DCMAKE_BUILD_TYPE=Release     -DLIBTORRENT_DIR="$PWD/work/libtorrent-rasterbar-$LIBTORRENT"     -DBOOST_ROOT="$BOOST_DIR"     -DBoost_INCLUDE_DIR="$BOOST_DIR"     -DBoost_NO_BOOST_CMAKE=ON     -DBUILD_SHARED_LIBS=OFF     -Dencryption=OFF     -DCMAKE_DISABLE_FIND_PACKAGE_OpenSSL=ON     -DCMAKE_DISABLE_FIND_PACKAGE_GnuTLS=ON     -DCMAKE_DISABLE_FIND_PACKAGE_LibGcrypt=ON

cmake --build "$build" --parallel "$(sysctl -n hw.ncpu)"

libraries=$(find "$build" -name '*.a')
echo "$libraries"
libtool -static -o "$output/libTorrentEngine.a" $libraries
ls -l "$output/libTorrentEngine.a"
if [ -f "$build/seeder" ]; then cp "$build/seeder" "$output/"; fi
