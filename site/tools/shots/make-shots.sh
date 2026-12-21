#!/bin/zsh
# Produces the site screenshots offscreen with the app's own renderers, without any screen capture. Pipeline: generate
# the fictional sample files, render them via dikiz-render / dikiz-host-tool shot (2x, dark; previews in English, the
# settings window in every language the app has), wrap the previews in a window frame with compose.py, write
# public/shots/<id>.webp and public/shots/<lang>/<id>.webp. Requires python3 with Pillow and fontTools.
#   site/tools/shots/make-shots.sh [work-dir]
set -euo pipefail
HERE=${0:A:h}
SITE=${HERE:h:h}
ROOT=${SITE:h}
WORK=${1:-$(mktemp -d)}
SRC=$WORK/src RAW=$WORK/raw THUMBS=$WORK/thumbs
mkdir -p $SRC $RAW $THUMBS
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
( cd $ROOT/Packages/DikizKit && swift build --product dikiz-render -q && swift build --product dikiz-host-tool -q )
BIN=$(cd $ROOT/Packages/DikizKit && swift build --show-bin-path)
python3 -I $HERE/make_samples.py $SRC
python3 -I $HERE/make_3mf.py $SRC/desk-organizer.3mf
# STIX Two Text is bundled with macOS (SIL OFL); converting it to WOFF2 only changes the container.
python3 -I -c "from fontTools.ttLib import TTFont; f = TTFont('/System/Library/Fonts/Supplemental/STIXTwoText.ttf'); f.flavor = 'woff2'; f.save('$SRC/STIXTwoText.woff2')"
L=(-AppleLanguages "(en)" -AppleLocale en_US)
shot() { (cd $SRC && $BIN/dikiz-render preview "$2" $RAW/$1.png --dark --size 800x458 "${@:3}" $L) }
shot family-markdown kas-dive-trip.md
shot family-code player.gd
shot family-3d-printing desk-organizer.3mf
shot family-archives site-export.zip
shot family-data orders.csv --appex DataPreview
shot family-media STIXTwoText.woff2
shot family-books the-time-machine.epub
shot family-diagrams architecture.drawio
shot family-text Projects
for f in kas-dive-trip.md deployment.yaml config.toml vase.gcode desk-organizer.3mf main.go level_1.tscn main.tf; do
  (cd $SRC && $BIN/dikiz-render thumbnail $f $THUMBS/$f.png --size 256 $L)
done
# The settings window, one picture per pane in every language the app has (App/Sources/<lang>.lproj): English is the
# neutral picture, the others go in public/shots/<site code>/. Try a File shows the made-up player.gd.
PANES=(general:settings-general families:settings-families tryFile:settings-try-file diagnostics:settings-diagnostics about:settings-about)
# About shows the build number a release made now would carry (UTC YYYYMMDDHHMM), not the local builds' number.
BUILD=$($ROOT/scripts/release/build-number.sh)
APP_LANGS=(${(f)"$(cd $ROOT/App/Sources && ls -d *.lproj | sed 's/\.lproj$//' | grep -v '^Base$')"})
for lang in $APP_LANGS; do
  for pane in $PANES; do
    extra=()
    [[ ${pane%%:*} == tryFile ]] && extra=(--file $SRC/player.gd)
    $BIN/dikiz-host-tool shot ${pane%%:*} $RAW/${pane#*:}-$lang.png --size 820x600 --dark --lang $lang --build $BUILD $extra
  done
done
OUT=$SITE/public/shots
C=$HERE/compose.py
for id title in family-markdown kas-dive-trip.md family-code player.gd family-3d-printing desk-organizer.3mf \
    family-archives site-export.zip family-data orders.csv family-media STIXTwoText.woff2 \
    family-books the-time-machine.epub family-diagrams architecture.drawio family-text Projects; do
  python3 -I $C window $RAW/$id.png $title $OUT/$id.webp
done
for lang in $APP_LANGS; do
  # site folders are lower case (pt-BR → pt-br, zh-Hans → zh-hans); English is the neutral picture
  dir=$OUT/${(L)lang}
  [[ $lang == en ]] && dir=$OUT
  for pane in $PANES; do python3 -I $C app $RAW/${pane#*:}-$lang.png $dir/${pane#*:}.webp; done
done
python3 -I $C finder $THUMBS $OUT/finder-thumbnails.webp kas-dive-trip.md:MD deployment.yaml:YAML config.toml:TOML vase.gcode:GCODE \
  desk-organizer.3mf:3MF main.go:GO level_1.tscn:TSCN main.tf:TF
