#!/bin/zsh
# Draws the pictures of README.md into docs/images/ (WebP, 2x), headless: previews and thumbnails with dikiz-render,
# the settings window with `dikiz-host-tool shot` (a window that is never ordered in). Nothing is registered, no window
# appears on screen, no setting of this Mac is read or written.
#
#   scripts/readme-images.sh [--keep-png DIR]
#
# The inputs are made up: docs/images/samples/ (a Markdown note, a Swift file, a .env file with fake values, a small
# project that is zipped here) and a G-code toolpath this script writes (a 40-layer cup). Needs cwebp and magick
# (Homebrew: webp, imagemagick).
#
# Not drawn here: docs/images/demo.gif, the animation under the first picture. It is cut from a screen recording of
# Finder and Quick Look (a made-up folder, the trailer's footage) with ffmpeg; change it by hand.
set -euo pipefail
ROOT=${0:A:h:h}
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
keep=""
[[ ${1:-} == --keep-png ]] && keep=${2:?--keep-png needs a folder}
for tool in cwebp magick python3; do command -v $tool >/dev/null || { echo "readme-images: $tool is missing" >&2; exit 2; }; done

samples=$ROOT/docs/images/samples
out=$ROOT/docs/images
work=$(mktemp -d "${TMPDIR:-/tmp}/dikiz-readme.XXXXXX")
trap 'rm -rf "${work:?}"' EXIT

(cd "$ROOT/Packages/DikizKit" && swift build --product dikiz-render -q && swift build --product dikiz-host-tool -q)
bin=$(cd "$ROOT/Packages/DikizKit" && swift build --show-bin-path)

# The made-up inputs.
cp "$samples/weather-station.md" "$samples/Weather.swift" "$samples/station.env" "$work/"
(cd "$samples" && zip -qrX "$work/demo-app.zip" demo-app)
python3 -I - "$work/calibration-cup.gcode" <<'PY'
import math, sys
lines = ["; Made-up G-code: a 20 mm calibration cup, for the README", "; layer_height = 0.2",
         "G28 ; home", "M104 S210", "M140 S60", "G90", "M82", "G92 E0"]
e = 0.0
for layer in range(1, 41):
    lines += [f";LAYER:{layer}", f"G1 Z{layer * 0.2:.2f} F600"]
    r = 10 + 3 * math.sin(layer / 40 * math.pi)
    for loop in range(2):
        rr = r - loop * 0.45
        pts = [(100 + rr * math.cos(t / 48 * 2 * math.pi), 100 + rr * math.sin(t / 48 * 2 * math.pi)) for t in range(49)]
        lines.append(f"G0 X{pts[0][0]:.3f} Y{pts[0][1]:.3f}")
        for i in range(1, len(pts)):
            e += math.dist(pts[i], pts[i - 1]) * 0.033
            lines.append(f"G1 X{pts[i][0]:.3f} Y{pts[i][1]:.3f} E{e:.5f} F1800")
    if layer <= 3:
        for k in range(-9, 10, 2):
            w = math.sqrt(max(0, (r - 0.9) ** 2 - k ** 2))
            e += 2 * w * 0.033
            lines += [f"G0 X{100 - w:.3f} Y{100 + k:.3f}", f"G1 X{100 + w:.3f} Y{100 + k:.3f} E{e:.5f} F2400"]
lines += ["M104 S0", "M140 S0", "G28 X0", "M84"]
open(sys.argv[1], "w").write("\n".join(lines) + "\n")
PY

png=$work/png
mkdir -p "$png"
# English with the US region, as the site's pictures (site/tools/shots/make-shots.sh): sizes and decimals do not follow
# the region of the Mac that draws them.
lang=(-AppleLanguages "(en)" -AppleLocale en_US)
render() { "$bin/dikiz-render" "$@" "${lang[@]}" >/dev/null; }
render preview "$work/weather-station.md" "$png/preview-markdown.png" --size 900x600
render preview "$work/calibration-cup.gcode" "$png/preview-gcode.png" --size 900x560
render preview "$work/Weather.swift" "$png/preview-code-dark.png" --dark --size 900x540
render preview "$work/station.env" "$png/preview-env.png" --size 900x330
render preview "$work/demo-app.zip" "$png/preview-zip.png" --expand --size 900x330
for f in weather-station.md Weather.swift station.env calibration-cup.gcode; do
  render thumbnail "$work/$f" "$png/thumb-$f.png" --size 256
done
"$bin/dikiz-host-tool" shot families "$png/settings-families.png" --dark >/dev/null
"$bin/dikiz-host-tool" shot tryFile "$png/settings-try-a-file.png" --file "$work/calibration-cup.gcode" >/dev/null
# About shows the build number a release made now would carry (UTC YYYYMMDDHHMM), not the local builds' number.
"$bin/dikiz-host-tool" shot about "$png/settings-about.png" --build "$("$ROOT/scripts/release/build-number.sh")" >/dev/null

# Finder's thumbnails side by side, each on a 2x tile with room around it.
tiles=()
for f in weather-station.md Weather.swift station.env calibration-cup.gcode; do
  magick "$png/thumb-$f.png" -resize 512x512 -background none -gravity center -extent 600x600 "$png/tile-$f.png"
  tiles+=("$png/tile-$f.png")
done
magick "${tiles[@]}" -background '#f2f2f4' +append -alpha remove -alpha off "$png/thumbnails.png"

mkdir -p "$out"
for name in preview-markdown preview-gcode preview-code-dark preview-env preview-zip thumbnails settings-families settings-try-a-file settings-about; do
  cwebp -quiet -q 90 -m 6 "$png/$name.png" -o "$out/$name.webp"
  echo "wrote docs/images/$name.webp ($(magick identify -format '%wx%h' "$out/$name.webp"))"
done
[[ -n $keep ]] && { mkdir -p "$keep"; cp "$png"/*.png "$keep/"; }
exit 0
