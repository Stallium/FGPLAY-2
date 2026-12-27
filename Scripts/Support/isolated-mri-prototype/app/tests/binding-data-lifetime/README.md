# PublishedBindingData ownership fixture

```sh
python3 Scripts/Support/isolated-mri-prototype/app/tests/binding-data-lifetime/run.py --output output/binding-data-unique
```

Extrae exactamente la estructura y método failure del stage privado indicado por root. Captura enum/campos reales; stubs explícitos de RbData, SharedState y API roots. Once casos plain/SAN +control original de clearing seguro, sin VM/app/game/device/sim. Verifica propiedad del heap, slots12, publicación previa al registro y no API tras cleanup. Pinned heap se rescata sólo en fixture; no aceptación GC/compaction o rb_raise/longjmp.

No cambia fuentes. Salida única obligatoria, hijo máximo20s y rawlogs separados. Evidencia completa: output/bloque2-resume-2026-10-03/private-binding-integration/binding-data-lifetime/RESULTADOS.md.
