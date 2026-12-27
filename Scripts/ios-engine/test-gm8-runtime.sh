#!/bin/bash
# GameMaker 8 runtime regression test (macOS, headless).
#
# 1. Builds the portable GM8 core plus the headless harness with clang++.
# 2. Runs the GML interpreter self-tests (no game data needed).
# 3. Plays a generated MIDI file through the music synthesizer with the output muted
#    (needs the SoundFont: FGPLAY_GM8_SF2, default .build/ios-engine/Assets).
# 4. When FGPLAY_GM8_EXE points at a GameMaker 8.0 executable, plays it without a
#    window and requires the room named by FGPLAY_GM8_EXPECT_ROOM (default:
#    InicioROOM, the title room of "Proyecto Reloaded"). For "Proyecto Reloaded" it
#    also runs Scripts/ios-engine/gm8-scenarios/proyecto-reloaded.txt and
#    proyecto-reloaded-dialog-input.txt on APFS clones of the game folder, so the
#    original saves are never touched.
#    FGPLAY_GM8_KEEP_SAVE=<dir> copies the slot-1 save the scenario leaves on Route 1
#    into <dir> (copy it to the game's data/partidas to load it in the app).
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
src="$root/Sources/GM8Runtime"
work="${TMPDIR:-/tmp}/fgplay-gm8-test-$$"
mkdir -p "$work/obj"
trap 'rm -rf "$work"' EXIT

pids=()
for f in "$src"/Core/*.cpp; do
    clang++ -std=c++17 -O2 -Wall -Wno-unused-parameter -c "$f" -o "$work/obj/$(basename "$f" .cpp).o" &
    pids+=($!)
done
clang++ -std=c++17 -fobjc-arc -O2 -I"$src/Public" -c "$src/Apple/GM8ApplePlatform.mm" -o "$work/obj/GM8ApplePlatform.o" &
pids+=($!)
clang++ -std=c++17 -fobjc-arc -O2 -I"$src/Public" -c "$src/Tools/gm8-headless.mm" -o "$work/obj/headless.o" &
pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
clang++ -fobjc-arc "$work"/obj/*.o -o "$work/gm8-headless" -lz \
    -framework Foundation -framework AVFoundation -framework AudioToolbox -framework CoreGraphics \
    -framework CoreText -framework ImageIO -framework QuartzCore

"$work/gm8-headless" --selftest

# Saves apart from the game folder, including a disk with no room left (a 2 MB image).
mkdir -p "$work/storage"
full=""
if hdiutil create -quiet -size 2m -fs HFS+ -volname FGplayFull "$work/full.dmg" &&
    hdiutil attach -quiet -nobrowse -mountpoint "$work/full" "$work/full.dmg"; then
    full="$work/full"
    trap 'hdiutil detach -quiet -force "$work/full"; rm -rf "$work"' EXIT
fi
"$work/gm8-headless" --storage-selftest "$work/storage" ${full:+--full-disk "$full"}
"$work/gm8-headless" --game-end-selftest "$work/game-end"

soundfont="${FGPLAY_GM8_SF2:-$root/.build/ios-engine/Assets/GeneralUser-GS.sf2}"
if [ -f "$soundfont" ]; then
    # Two bars of a piano scale over a drum beat, format 0.
    python3 - "$work/scale.mid" <<'PY'
import struct, sys
events = bytearray()
def ev(delta, data):
    out = [delta & 0x7F]
    delta >>= 7
    while delta:
        out.insert(0, (delta & 0x7F) | 0x80)
        delta >>= 7
    events.extend(bytes(out) + bytes(data))
ev(0, [0xFF, 0x51, 3, 0x07, 0xA1, 0x20])  # 120 bpm
ev(0, [0xC0, 0])
for note in [60, 62, 64, 65, 67, 69, 71, 72]:
    ev(0, [0x90, note, 100])
    ev(0, [0x99, 36, 90])
    ev(240, [0x80, note, 0])
    ev(0, [0x89, 36, 0])
ev(0, [0xFF, 0x2F, 0])
track = b"MTrk" + struct.pack(">I", len(events)) + bytes(events)
open(sys.argv[1], "wb").write(b"MThd" + struct.pack(">IHHH", 6, 0, 1, 480) + track)
PY
    "$work/gm8-headless" --midi-selftest "$soundfont" "$work/scale.mid"
else
    echo "SKIP MIDI: no SoundFont at $soundfont (set FGPLAY_GM8_SF2)."
fi

if [ -n "${FGPLAY_GM8_EXE:-}" ]; then
    expect="${FGPLAY_GM8_EXPECT_ROOM:-InicioROOM}"
    "$work/gm8-headless" --exe "$FGPLAY_GM8_EXE" --frames "${FGPLAY_GM8_FRAMES:-600}" \
        --out "$work" --expect-room "$expect"
    case "$(basename "$FGPLAY_GM8_EXE")" in
    "Proyecto Reloaded"*)
        game="$work/game"
        cp -cR "$(dirname "$FGPLAY_GM8_EXE")" "$game" 2>/dev/null || cp -R "$(dirname "$FGPLAY_GM8_EXE")" "$game"
        touch "$work/before-play"
        "$work/gm8-headless" --exe "$game/$(basename "$FGPLAY_GM8_EXE")" \
            --save-dir "$work/saves" \
            --script "$root/Scripts/ios-engine/gm8-scenarios/proyecto-reloaded.txt" --out "$work" |
            grep -E "ASSERT|UNTIL|SCRIPT|DONE"
        # The game folder is only read: what was played is in the save folder.
        changed="$(find "$game" -type f -newer "$work/before-play" | head -5)"
        [ -z "$changed" ] || { echo "FAIL the game wrote in its own folder: $changed"; exit 1; }
        ls "$work/saves/data/partidas/"reloaded1.* >/dev/null
        echo "SAVES apart from the game folder: $(find "$work/saves" -type f | wc -l | tr -d ' ') files"
        # Dialog and name-keyboard input on a second copy (a new game, no save in the way).
        game2="$work/game2"
        cp -cR "$(dirname "$FGPLAY_GM8_EXE")" "$game2" 2>/dev/null || cp -R "$(dirname "$FGPLAY_GM8_EXE")" "$game2"
        "$work/gm8-headless" --exe "$game2/$(basename "$FGPLAY_GM8_EXE")" \
            --script "$root/Scripts/ios-engine/gm8-scenarios/proyecto-reloaded-dialog-input.txt" --out "$work" |
            grep -E "ASSERT|UNTIL|SCRIPT|DONE"
        if [ -n "${FGPLAY_GM8_KEEP_SAVE:-}" ]; then
            # Slot 1 saved on Route 1 after the battle, for the game's loader in the app.
            mkdir -p "$FGPLAY_GM8_KEEP_SAVE"
            cp "$work"/saves/data/partidas/reloaded1.* "$FGPLAY_GM8_KEEP_SAVE/"
            echo "SAVE kept in $FGPLAY_GM8_KEEP_SAVE"
        fi
        ;;
    esac
else
    echo "SKIP game run: set FGPLAY_GM8_EXE to a GameMaker 8.0 executable to play it headless."
fi
echo "PASS gm8 runtime"
