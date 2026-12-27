# Cohorte v35: joins reales y cleanup completo

`run-v35.py` conserva el runner v33 y sus fixtures. Exige el recibo v35 SHA `f80f57f7d97e9b8be345cbc9b3757bb91e912f685d942b9b02778d37c294554c` y las tres librerías fijadas por root. No altera esos builds, el runtime ni el runner v33.

Cada dialecto ejecuta A/B en un único proceso puro MRI. Conserva los gates TIME, ENV, STDIO, kernel slots, máscaras MAIN/peer, recursos y descarga. Añade:

- Dlsym obligatorio de `rpgmr_session_signals_pending_workers` y `rpgmr_session_cleanup_complete`.
- Antes de init Ruby: pending=0, complete=0.
- Antes de cleanup: complete=0; pending se registra, sin exigir cero mientras la VM sigue viva.
- Tras cleanup y antes de dispose: pending=0, complete=1. El código de retorno de cleanup se registra aparte y debe ser cero para esta fixture sin excepciones.
- Recibos de enlace con exactamente 11 símbolos privados y 6 públicos, incluidos pthread_join privado y pending_workers público.
- Verificación del input congelado: disarm rechaza workers pendientes; los tres patches core contienen la barrera disarm y el hook de completion.

El host no observa directamente el instante anterior a disarm dentro de `ruby_cleanup`. La comprobación interna real y el hook completion establecen esa relación; no se inventa un timestamp del host. El recuento de threads nativos sigue como observación adicional y no sustituye pending/joins.

El proceso externo tiene timeout de 30 segundos. El primer fallo detiene los dialectos siguientes, conserva stdout/stderr/inputs y apaga F4AA. Ninguna app, juego ni dispositivo físico participa.

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/private-time-mri/run-v35.py \
  --build-receipt /tmp/rpgmr-isolated-mri-v35-worker-joins-sim-20261003/receipt.json \
  --output output/bloque2-resume-2026-10-02/private-time-mri/v35-worker-join-ab-run-1 \
  --execute-confirmed
```

La ejecución requiere coordinación explícita con root y F4AA apagado; el directorio de salida debe ser nuevo.
