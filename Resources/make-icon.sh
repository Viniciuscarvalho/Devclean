#!/bin/bash
# Regera os PNGs e o AppIcon.icns a partir do AppIcon.svg.
# No macOS usa qlmanage/rsvg-convert para rasterizar e iconutil para empacotar.
set -euo pipefail
cd "$(dirname "$0")"

if command -v rsvg-convert >/dev/null 2>&1; then
  render() { rsvg-convert -w "$1" -h "$1" AppIcon.svg -o "$2"; }
elif command -v magick >/dev/null 2>&1; then
  render() { magick -background none -density 600 AppIcon.svg -resize "$1x$1" "$2"; }
else
  echo "Instale o rsvg-convert (brew install librsvg) ou o ImageMagick." >&2
  exit 1
fi

mkdir -p AppIcon.iconset
render 16   AppIcon.iconset/icon_16x16.png
render 32   AppIcon.iconset/icon_16x16@2x.png
cp AppIcon.iconset/icon_16x16@2x.png AppIcon.iconset/icon_32x32.png
render 64   AppIcon.iconset/icon_32x32@2x.png
render 128  AppIcon.iconset/icon_128x128.png
render 256  AppIcon.iconset/icon_128x128@2x.png
cp AppIcon.iconset/icon_128x128@2x.png AppIcon.iconset/icon_256x256.png
render 512  AppIcon.iconset/icon_256x256@2x.png
cp AppIcon.iconset/icon_256x256@2x.png AppIcon.iconset/icon_512x512.png
render 1024 AppIcon.iconset/icon_512x512@2x.png

iconutil -c icns AppIcon.iconset -o AppIcon.icns
echo "AppIcon.icns gerado."
