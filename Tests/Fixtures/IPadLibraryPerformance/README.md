# iPad library performance fixtures

The UI-test app creates deterministic in-memory libraries by setting
`RPGMR_IOS_AUTOMATION_LIBRARY_COUNT` to `0`, `8`, or `60`. These entries are
ephemeral, never enter the persistent manifest, and never start artwork scans.

`fixture-spec.json` is the shared contract for manual A12Z runs. The foundation
suite generates a real 8192×8192 PNG plus corrupt and missing-image cases in
the test container, then proves the cache downsamples the valid image to the
active profile limit and reaches zero active work. This keeps the repository
small while exercising real ImageIO input. The physical matrix combines those
artwork cases with the three library sizes above.
