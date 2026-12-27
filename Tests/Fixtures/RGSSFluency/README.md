# Real RGSS fixture preparation

Run `python3 Scripts/ios-engine/make-fluency-rgss-fixtures.py --output NEW_DIRECTORY`.
Creates six independent keyboard projects (legacy/modern × 40/50/60) and one
keyboard-free project rotating 40/50/60 every 15 monotonic seconds. It refuses
overwrite. Ruby syntax and binary Marshal/Deflate roundtrip are preparation
checks; neither is a game execution or UIKit input pass.

Use the existing app automation import path `RPGMR_IOS_FIXTURE_GAME_PATH` and
profile `generic_xp_fixture`, with a copied generated project in an owned
simulator's `/RPGMR-Automation/` folder. Coordinate the exact app, simulator and
container before launch. Turbo must be requested through the real host UI/API;
the fixture never simulates a scale ACK or injects text. Type `ñá`, backspace,
test cursor/delete and twelve-character limit. Compare hex text records and
screenshots. Legacy original update must stay at one after real Win32 handles
are constructed; modern reads have one owner. Visible keyboard and actual
native Input.gets consumption are separate evidence.

RGSS Bitmap/Sprite, Input, Win32API handles, System.uptime, file decoding and GC
are real native interfaces. Window/cursor classes are deliberately synthetic.
Their definitions precede Main so production postloads wrap them. An absent
adapter, missing monotonic interface or repeated legacy desktop update fails
explicitly. No text is automatically supplied and no runtime success is
claimed from mere preparation.

Movement is two pixels per logical tick. `RPGMR_FLUENCY_SAMPLE` logs tick count,
unwrapped pixels, position and monotonic elapsed time about once per second;
compare deltas with the bridge's effective scale and frame snapshot. The
cadence project also decodes one tiny PNG every five seconds and calls GC every
eight seconds, emitting bounded measured durations to the managed runtime log.
Run lifetime is 90 monotonic seconds. Only these synthetic fixtures log their
entered synthetic text; production-game text logging is not introduced.
