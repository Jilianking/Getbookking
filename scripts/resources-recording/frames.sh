#!/bin/bash
# ./frames.sh work/raw/ios-inbox.mov
# For a web recording (a folder of frames), render a spec with no "segments" first, then run this on work/out/<name>.mp4.
# Dumps a frame every 0.5s and a labeled contact sheet so you can pick cut points for a spec.
set -e
cd "$(dirname "$0")"
[ -x work/bin/vidtool ] || ./build-tools.sh
n=$(basename "$1" .mov)
rm -rf "work/frames/raw-$n"
work/bin/vidtool frames "$1" "work/frames/raw-$n" 0.5 200
work/bin/sheet "work/frames/raw-$n" "work/frames/raw-$n-sheet.jpg" 13
echo "open work/frames/raw-$n-sheet.jpg"
