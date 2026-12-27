# Rapidcsv header regression

```sh
python3 Scripts/ios-engine/test-rapidcsv-regression.py --output output/rapidcsv-unique
```

Cuatro headers reales (before/current de ambos motores), plain y ASan/UBSan. Ocho casos pequeños por cohorte con CSVs propios: BOM/noBOM, tamaños0–2, prefijos BOM incompletos, BOMsolo y quoted Unicode. Exige lectura, Save(path) y Save(ostream), entradas intactas y salidas byte-idénticas al control anterior. No cambia producto, no corre MRI/app/game/device/sim. Gate cero-constructors sigue separado.

Evidencia: output/bloque2-resume-2026-10-03/private-binding-integration/rapidcsv-regression/RESULTADOS.md.
