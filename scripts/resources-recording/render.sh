#!/bin/bash
# ./render.sh                 -> renders every spec in specs/
# ./render.sh ios-text web-take -> renders just those
# Writes work/out/<name>.mp4 + .jpg, a contact sheet in work/frames/<name>-sheet.jpg,
# then copies the mp4 + jpg into web/marketing/assets/resources/.
set -e
cd "$(dirname "$0")"
[ -x work/bin/vidtool ] || ./build-tools.sh
mkdir -p work/out work/frames
SITE_ASSETS="../../web/marketing/assets/resources"
mkdir -p "$SITE_ASSETS"
names=("$@")
if [ ${#names[@]} -eq 0 ]; then for f in specs/*.json; do names+=("$(basename "$f" .json)"); done; fi
for n in "${names[@]}"; do
  work/bin/vidtool render "specs/$n.json"
  rm -rf "work/frames/$n"
  work/bin/vidtool frames "work/out/$n.mp4" "work/frames/$n" 0.5 160 >/dev/null
  work/bin/sheet "work/frames/$n" "work/frames/$n-sheet.jpg" 16
  cp "work/out/$n.mp4" "work/out/$n.jpg" "$SITE_ASSETS/"
done
echo "copied to web/marketing/assets/resources/"
