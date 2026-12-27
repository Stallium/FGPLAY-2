# Cursor deadline: métodos reales y espera extraída

Runner desde la raíz, usando una carpeta de evidencia nueva:

```sh
python3 Scripts/ios-engine/test-cursor-deadline.py --output output/cursor-deadline-unique
```

Congela ambos motores y el backup original indicado por root; extrae seis métodos, campos de cursor y el tramo de espera de process. La clase mínima y las fronteras SDL son stubs explícitos. Doce casos por tres ramas en plain/ASanUBSan y un getter concurrente TSan. Los controles seguros reconstruidos sin expiración deben fallar; el timer original sólo se inspecciona, no se ejecuta. Timeouts acotados, stdout/stderr por caso y refusal de output existente.

No corre app/juego/sim/device ni timer/video/audio real. Ver evidencia y límites en output/bloque2-resume-2026-10-03/cursor-deadline/RESULTADOS.md.
