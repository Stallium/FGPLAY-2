# Finalizador ABI3 — static fixtures

`python3 Scripts/Support/isolated-mri-prototype/app/tests/finalizer-abi3/run.py --output NUEVA_RUTA`

Prueba el finalize.py real congelado; no copia su lógica. Fixtures son árboles app/framework sintéticos con cabecera Mach-O thin arm64 y LC_BUILD_VERSION, sin segmentos/código ejecutable; jamás se cargan. JSON receipts, SHA256, fingerprints, plists y metadata de fixture son reales para esos bytes, pero no representan builds reales.

37 casos: preflight/finalize simulator+device; corruptionsABI/hash/flags/fingerprint/capabilities/platform/gates/host/source/app/identity/frameworks; preserve-existing-output; fallos top-level-copy2/write-identity/write-receipt; cambios externos controlados de bindingreceipt/source durante copia; race de destino vacío comprobada con renamex_np real de Darwin. Todos verifican conservación de originales por mapas de bytes. Los cambios externos intencionales se distinguen del finalizador y son las únicas diferencias permitidas.

El manifest de fuente se construye independientemente con16 rutas de todas las carpetas/ficheros del scope, más exclusions que existen. El snapshot queda bajo ancestro output a propósito: detectó el filtro absoluto de xcschemes y ahora es regresión positiva. Finalizer enum y sourcecaps son declarados sintéticos; no certifican gameplay o runtime.

Output único, stops first failure, fuentes antes/después, originales y partial stages conservados. Sólo Python y filesystem/Mac rename exclusivo; no SDK build, firma, app/VM/juego/sim/red/device. No sanitizer aplicable a este harness Python; cabeceras nativas nunca se ejecutan.
