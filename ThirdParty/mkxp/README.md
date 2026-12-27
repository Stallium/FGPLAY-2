# mkxp integration point

Place an Apple-compatible `mkxp` build here when you are ready to connect native RGSS execution.

Recognized runner paths:
- `ThirdParty/mkxp/mkxp`
- `ThirdParty/mkxp/bin/mkxp`

Current repository behavior:
- `RGSSRuntimeKit` already generates `mkxp.conf`.
- Pokémon and compatibility scripts are materialized into a per-game runtime folder.
- The launcher can prepare a complete RGSS session and report whether the runner binary is present.

Recommended next step:
- Build or port `mkxp` for macOS arm64 first.
- Then expose a `Process` launch path on macOS.
- After that, adapt the same core for iOS packaging constraints.
