# select / pselect dirigido

Sólo el contrato añadido después del inventario preparatorio. Host CLI y caller
declarations están en TU separadas de la dylib del módulo real. Se usan copias
selladas pre-tracking; no se compilan fuentes runtime vivas.

`run.py --output <nuevo-output-con-trio-sellado> --baseline-build-receipt /tmp/rpgmr-isolated-mri-v27-private-signals-sim-20261002/receipt.json`

El directorio de salida debe existir únicamente con el trio runtime congelado
y source-pins.json, sin receipt.json. El runner conserva cada resultado, para al
primer fallo, acota todos los hijos a 15 segundos y usa entorno mínimo propio.

Seis casos plain y ASan/UBSan: base con backing FD>1024; alias dinámico con
logical0 + el mismo entero físico + otro FD alto y writer lógico (oracle libc);
timeout/closedlogical/ABI-invalid con buffers intactos; pselect readiness; y
base/extendido con señal pendiente y MAIN/peer de máscaras distintas. El callback
usa pipe write, sigprocmask de consulta y atomics int lock-free; se mantiene vivo
con handoff explícito hasta observar MAIN/peer. El worker exige recuperar su
máscara tras pselect sin ninguna restauración manual del test. Ningún sleep.

El límite de FD se amplía exclusivamente en cada hijo hasta 1280 si el hard
limit existente lo permite. No se modifica configuración global. Host0 es pipe
vacío propio del hijo; host1/2 son archivos propios; FDs/flags/offsets/bytes
siguen iguales. No se consumen entradas seleccionadas. Unload requiere NOLOAD
vacío y FD count estable. fileno_unlocked se conserva como observación preparatoria
inline, fuera de los asserts de soporte nuevo.

Control reconstruido: mismo caller y misma expectativa dinámica contra trio
previo congelado, que debe fallar ENOTSUP. No se cargan MRI ni apps. Se compilan
seis objetos Werror Mac/device/simulator, sin ejecutar iOS ni hacer builds app.

El primer run selló por carrera el trio nuevo como supuesto baseline antiguo:
los 12 positivos pasan, pero ese control no discrimina y el recibo queda FAIL.
`complete.py` conserva ese historial, comprueba los 12 resultados/hashes y
ejecuta únicamente el negativo correcto desde inputs v27 y los objetos pendientes.
La versión actual de run.py rechaza un baseline con hashes iguales al candidato
antes de compilar o ejecutar. No se repitieron los 12 casos positivos.
