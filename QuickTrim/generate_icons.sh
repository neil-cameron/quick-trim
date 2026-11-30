#!/bin/bash

set -euo pipefail

# Generate macOS app icons.
# Default source: ../Icon/QuickTrim-icon-transparent-1024.png — the full-bleed
# rounded tile with transparent corners. It is placed on Apple's macOS icon
# grid (an 824px tile centred in a 1024px canvas) with a soft drop shadow, so
# the Dock and Finder show no dark square and the icon matches its neighbours.
# Optional SVG fallback: --svg

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ICON_DIR="$SCRIPT_DIR/QuickTrim/Assets.xcassets/AppIcon.appiconset"
SVG_FILE="$ICON_DIR/QuickTrimIcon.svg"
PNG_FILE="$SCRIPT_DIR/../Icon/QuickTrim-icon-transparent-1024.png"

SIZES=(16 32 64 128 256 512 1024)

# Compose the 1024px master: tile scaled to 824px at (100,100) over a
# blurred 32% black shadow offset 10px down.
make_master() {
    local source_png="$1"
    local output="$2"
    ffmpeg -v error -y -i "$source_png" -filter_complex \
        "[0]scale=824:824:flags=lanczos,format=rgba,split[t][s];[s]colorchannelmixer=rr=0:gg=0:bb=0:aa=0.32,pad=1024:1024:100:110:color=black@0,gblur=sigma=11[sh];[t]pad=1024:1024:100:100:color=black@0[tp];[sh][tp]overlay=format=auto,format=rgba" \
        -frames:v 1 "$output"
}

generate_from_png() {
    local master_png="$1"
    local size="$2"
    local output="$3"
    ffmpeg -v error -y -i "$master_png" \
        -vf "scale=${size}:${size}:flags=lanczos,format=rgba" \
        -frames:v 1 "$output"
}

if [[ "${1:-}" == "--svg" ]]; then
    if ! command -v rsvg-convert >/dev/null 2>&1; then
        echo "rsvg-convert not found. Install with: brew install librsvg"
        exit 1
    fi

    echo "Using SVG source: $SVG_FILE"
    for size in "${SIZES[@]}"; do
        output="$ICON_DIR/icon_${size}x${size}.png"
        rsvg-convert -w "$size" -h "$size" "$SVG_FILE" -o "$output"
        echo "Generated: icon_${size}x${size}.png"
    done
    exit 0
fi

if [[ ! -f "$PNG_FILE" ]]; then
    echo "PNG source not found: $PNG_FILE"
    echo "Pass --svg to use QuickTrimIcon.svg instead."
    exit 1
fi

if ! command -v ffmpeg >/dev/null 2>&1; then
    echo "ffmpeg not found; it is needed to compose the icon (brew install ffmpeg)."
    exit 1
fi

echo "Using transparent PNG source: $PNG_FILE"
MASTER="$(mktemp -t quicktrim-icon).png"
trap 'rm -f "$MASTER"' EXIT
make_master "$PNG_FILE" "$MASTER"
for size in "${SIZES[@]}"; do
    output="$ICON_DIR/icon_${size}x${size}.png"
    generate_from_png "$MASTER" "$size" "$output"
    echo "Generated: icon_${size}x${size}.png"
done

echo "Done. AppIcon assets updated in: $ICON_DIR"
