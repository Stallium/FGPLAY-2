# FGplay engine for iPhone and iPad

> The RPG Maker XP / VX / VX Ace engine of [FGplay](https://github.com/Stallium/FGPLAY-2) on iOS and iPadOS, based on [mkxp-z](https://github.com/mkxp-z/mkxp-z).

[![License](https://img.shields.io/badge/license-GPLv2%2B-blue.svg)](#license)
[![Upstream](https://img.shields.io/badge/upstream-mkxp--z-blue.svg)](https://github.com/mkxp-z/mkxp-z)

This is the engine FGplay runs RPG Maker games with on iPhone and iPad. Upstream mkxp-z doesn't target mobile Apple platforms, and this engine has diverged enough that upstream convergence is not a goal, though individual fixes can still go upstream as targeted patches.

## Table of Contents

- [Background](#background)
- [Highlights](#highlights)
- [Layout](#layout)
- [Build](#build)
- [Contributing](#contributing)
- [License](#license)
- [Credits](#credits)

## Background

The original mkxp-z runs RPG Maker XP / VX / VX Ace games on desktop Linux, macOS, and Windows. iOS adds constraints that desktop builds never have to think about:

- Apps can't kill themselves and respawn between games. SDL, the GL context, OpenAL, and the active Ruby VM stay alive for the entire process lifetime.
- Apple deprecated OpenGL ES in iOS 12 and the legacy EAGL path crashed on rotation, so this engine renders through ANGLE (OpenGL ES on top of Metal) exclusively.
- App Store review rules forbid programmatic process termination anywhere in the codebase.
- RPG Maker games span several Ruby generations (1.8, 1.9, 3.x) and a single host Ruby can't cover all of them.

This engine addresses each of those plus the usual Apple-platform quirks (CAMetalLayer rotation, AVAudioSession coordination, screen-FBO capture timing for SwiftUI pause snapshots).

## Highlights

- **Multi-Ruby native dispatch.** Three Ruby interpreters (1.8, 1.9, 3.1) ship in the binary as per-version merged `.o` files with hidden symbol islanding. The host picks which one to dispatch to per game via `mkxp_setActiveRubyVersion()`. Vintage RGSS1 games run on actual Ruby 1.8; modern mkxp-z forks run on 3.1.
- **Persistent engine state.** SDL, the ANGLE EGL context, OpenAL, and the active Ruby VM survive the entire process lifetime. Sessions reuse one set of resources.
- **ANGLE rendering.** OpenGL ES over Metal. The legacy EAGL path was removed.
- **Syntax-transform patches on Ruby 3.1.** Mixed-grammar Pokemon Essentials forks (1.8 syntax + 1.9+ runtime methods) parse on Ruby 3.1's VM with the [PR #304](https://github.com/mkxp-z/mkxp-z/pull/304) patches applied. Activated per game via `mkxp_setSyntaxTransformMode()`.
- **`src/app_bridge.h`.** Small C ABI that the SwiftUI host calls into for pause, resume, input injection, game-path handoff, and similar lifecycle operations. The host never touches engine internals.
- **Clean exit handling.** `Kernel.exit!` and `Process.exit!` redirect to `Kernel.exit` so the engine catches `SystemExit`. App Store guideline 2.5.1 forbids programmatic process termination, so the engine sets a clean-exit flag and the host shows an alert instead of killing the process.

## Layout

```
binding/         Ruby C extension layer (per-version compiled)
src/             Engine core (graphics, audio, input, scripting bridge)
src/theoraplay/  Vendored ogg/theora decoder (upstream)
syntax-transform/3.1/   Ruby 3.1 parser patches for legacy grammar
scripts/         Ruby preload + postload shims
```

## Build

This engine is a submodule of the [FGplay repository](https://github.com/Stallium/FGPLAY-2) (`ThirdParty/mkxp-z-apple-mobile`, branch `engine/mkxp-z-apple-mobile`) and is built from there, together with the app, the native dependency libraries, and the packaging. **It does not build standalone.** See the build section of the FGplay README for the commands (`Scripts/dev/build-ios-deps.sh`, then `Scripts/dev/build-ios-sim.sh`).

Desktop builds (macOS / Linux / Windows) are not supported. Desktop-specific code paths, build system files (meson, platform Makefiles, the macOS Xcode project), and platform shims have all been removed. Use [upstream mkxp-z](https://github.com/mkxp-z/mkxp-z) for desktop.

## Contributing

Issues and pull requests are welcome on the [FGplay repository](https://github.com/Stallium/FGPLAY-2/issues). Engine changes that cross the host boundary, such as `src/app_bridge.h`, go together with the matching change in the FGplay app; open an issue first if you're proposing one.

When opening a PR:

- Run `bun install` once so LeftHook installs the local hooks.
- Keep the FGplay iOS build and the engine tests (`python3 Scripts/dev/run-engine-tests.py` in the FGplay repository) green.
- Match the existing code style; no formatter is enforced.
- Reference any related issue.

## License

[GPLv2+](https://www.gnu.org/licenses/old-licenses/gpl-2.0.html), matching upstream.

## Credits

- The [mkxp-z contributors](https://github.com/mkxp-z/mkxp-z/graphs/contributors) and [Ancurio](https://github.com/Ancurio) for the original [mkxp](https://github.com/Ancurio/mkxp).
- [JoiPlay](https://github.com/joiplay) for the [Ruby 1.8 cross-compilation work](https://github.com/joiplay/ruby) and the multi-Ruby dispatch model.
- [white-axe](https://github.com/white-axe) for [PR #304](https://github.com/mkxp-z/mkxp-z/pull/304), the Ruby 3.1 syntax-transform patches.
- Everyone listed in [AUTHORS](AUTHORS).
