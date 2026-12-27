# Core cleanup completion: fixture preparada

Estado: **no compilada ni ejecutada** durante la preparación. Se necesita confirmación de hashes v35 y uso exclusivo del simulador F4AA antes de `--execute-confirmed`.

Se reutilizan `mri-fixture-host.c` (API/init/source y recuento de imágenes), el broker permanente real y utilidades de subprocess del runner STDIO. No se llama al cleanup legacy, que dispone TLS sin conocer el nuevo recibo. El host instala el broker una vez y ejecuta una sola VM en un worker nativo propietario. ENV, STDIO y TIME son privados y explícitos antes de MRI. Cada escenario se lanza en **otro proceso**, sin A/B ni reintento de una VM parcial.

| Escenario, por MRI18/19/31 | Preparación | Oráculo necesario | Disposición |
|---|---|---|---|
| `at-exit-error` | `at_exit` escribe `FINALIZER-RAN` y levanta excepción sintética | status≠0, completion=1, pending_workers=0, una lease propietaria | TIMEdestroy → TLS/zone/ENVdispose → STDIOdestroy → leave → restauración sólo máscara/altstack del propietario → finish → dlclose; imagen ausente |
| `extra-lease` | Worker HOST se vincula al broker mediante callback HOST; barrera condition mantiene la segunda lease hasta después de cleanup | status=EXIT_FAILURE, errno=EBUSY, completion=0, pending_workers=0 y leases=2; finalizador sí ejecutado | soltar y pthread_join HOST; completion sigue0 y lease propietaria sigue1; **sin** segundo cleanup, TLS/zone/ENV/TIME/STDIOdispose, leave/finish ni dlclose; `_exit` del proceso descartable |

La lease adicional no es un worker creado por la imagen y no incrementa el nuevo registro `pending_workers`. Por ello discrimina específicamente la barrera de broker.disarm sin depender de la cobertura de pthread_join de imágenes.

El marcador Ruby es sintético y compatible con1.8. C conserva `errno` inmediatamente al volver de cleanup. Se comprueba EBUSY con la constante nativa en el host; el parser Python no inventa valores errno de Darwin. Las condiciones se sincronizan sin sleeps. No se envían señales al worker adicional.

Ejecución futura, únicamente tras autorización:

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/core-cleanup-gate-mri/run.py \
  --build-receipt /private/tmp/rpgmr-isolated-mri-v35-worker-joins-sim-20261003/receipt.json \
  --build-receipt-sha256 HASH_CONFIRMADO_ROOT \
  --broker-sha256 HASH_CONFIRMADO_ROOT \
  --output output/bloque2-resume-2026-10-02/core-cleanup-gate-mri/v35-directed-1 \
  --execute-confirmed
```

El runner verifica receipt built y cinco ABIs, hashes de todos los inputs y tres dylibs; congela fuentes propias y auxiliares; compila sólo el host CLI de prueba; exige F4AA apagado y lo apaga al terminar. Orden18positivo→18negativo→19positivo→19negativo→31positivo→31negativo. Primer fallo conserva stdout/stderr/archivos y detiene la cohorte. No apps, bibliotecas personales ni dispositivos físicos.

Límites: no instrumenta todos los destructores internos ni prueba fugas/cero recursos en quarantine (son retenidos deliberadamente). Las rutas internas antes/después del disarm se fijan por patches y el nuevo recibo real; no se deduce limpieza a partir únicamente del status de Ruby. Esta prueba no convierte el core privado en producto aprobado.
