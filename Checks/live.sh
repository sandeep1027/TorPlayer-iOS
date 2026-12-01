#!/bin/bash
# End to end on the build machine: seeder, engine, stream server and VLC.
# Needs ffmpeg, VLC and the engine built with "PLATFORM=mac Engine/build.sh".
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
vlc=${VLC:-/Applications/VLC.app/Contents/MacOS/VLC}

# Three minutes at 6 Mbit/s, with the index at the end, as most MKV releases have.
mkdir "$work/seed"
ffmpeg -loglevel error -f lavfi -i testsrc2=size=1280x720:rate=24 -f lavfi -i sine=frequency=440 \
    -t 180 -c:v libx264 -preset ultrafast -b:v 6M -minrate 6M -maxrate 6M -bufsize 6M \
    -x264-params nal-hrd=cbr -c:a aac -shortest "$work/seed/film.mkv"
ls -l "$work/seed"

sed '/^import TorPlayerCore$/d' Sources/StreamServer.swift >"$work/StreamServer.swift"
cp Checks/live.swift "$work/main.swift"
swiftc -swift-version 5 -o "$work/live" -import-objc-header Engine/tpengine.h \
    Core/Sources/TorPlayerCore/*.swift "$work/StreamServer.swift" "$work/main.swift" \
    -LEngine/lib/mac -lTorrentEngine -lc++ -framework CoreFoundation -framework SystemConfiguration

result=0
for start in 0 100; do
    # 1.5 MB a second: twice what the film needs.
    Engine/lib/mac/seeder "$work/seed" film.mkv 1500000 >"$work/magnet.txt" &
    seeder=$!
    for _ in $(seq 1 60); do
        grep -q magnet "$work/magnet.txt" && break
        sleep 1
    done
    rm -rf "$work/downloads" "$work/resume"
    if ! "$work/live" "$(head -n 1 "$work/magnet.txt")" "$work" "$vlc" "$start"; then
        result=1
        echo "--- what VLC said"
        grep -E "http|mkv|access|stream|error|seek|buffering" "$work/vlc-$start.log" |
            grep -v "looking for" | head -n 120 || true
    fi
    kill "$seeder"
    wait "$seeder" 2>/dev/null || true
done
# Bound to an interface, as with "VPN only": nothing may arrive through one that
# does not exist, and everything through the one the seeder is on.
Engine/lib/mac/seeder "$work/seed" film.mkv 1500000 >"$work/magnet.txt" &
seeder=$!
for _ in $(seq 1 60); do
    grep -q magnet "$work/magnet.txt" && break
    sleep 1
done
rm -rf "$work/downloads" "$work/resume"
if "$work/live" "$(head -n 1 "$work/magnet.txt")" "$work" "$vlc" 0 utun97 >"$work/bound.log"; then
    echo "error: torrent traffic left although its interface does not exist"
    result=1
elif grep -q "no file list" "$work/bound.log"; then
    echo "pass: nothing is sent when the allowed interface is missing"
else
    echo "error: unexpected result with a missing interface"
    cat "$work/bound.log"
    result=1
fi
rm -rf "$work/downloads" "$work/resume"
if "$work/live" "$(head -n 1 "$work/magnet.txt")" "$work" "$vlc" 0 lo0; then
    echo "pass: traffic flows through the allowed interface"
else
    result=1
fi
kill "$seeder"
wait "$seeder" 2>/dev/null || true
exit $result
