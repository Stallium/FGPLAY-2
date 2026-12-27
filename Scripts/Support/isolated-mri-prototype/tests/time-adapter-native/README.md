# Lifecycle/TLS del adaptador TIME real

Runner nativo Mac, DSO `RTLD_LOCAL`, sin MRI/app/sim/dispositivo. Pins exactos
del adaptador/header aceptados por root; congela ENV real privado, TZ privado,
formatter, locale y ambos vendors. El caller compila separado con declaraciones
libc normales y sus imports deben enlazar localmente contra la DSO.

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/time-adapter-native/run.py \
  --output output/bloque2-resume-2026-10-02/time-adapter-native/NUEVO_DESTINO
```

Destinos existentes se rechazan. Todos los objetos (incluidos caller y host)
se compilan con C11/O2/Wall/Wextra/Werror, plain y ASan/UBSan. El runner
preserva primer fallo y detiene la siguiente variante. No imprime el entorno
personal del usuario: el child recibe entorno mínimo y usa datos sintéticos.

El host configura TZ/locale de proceso **sólo al inicio desechable**, captura
su firma y después no los restaura ni cambia. La DSO tiene ENV separado con TZ
ausente; la inicialización correcta declara default GMT-2 + locale C.
Pruebas: rechazo antesENV, init fallida y retry, cambios privadosTZ y delete,
readiness, formatter/charmap en integración mínima, dos workers con buffers
localtime/gmtime individuales, EPERM desde worker, EBUSY con buffers vivos,
join y desaparición de esos buffers, TIME destroy → ENV destroy → dlclose,
rechazo de reinicialización y ausencia por NOLOAD.

Barreras de condición y joins fijan las vidas de workers sin sleeps. La API
cuenta buffers conocidos; esto **no demuestra quiescencia de todos los
callers `_r`/strftime/locale**. No se dispara una carrera de destroy contra
callers activos ni se amplía ese contrato. No matriz de formatter, MRI,
asctime/ctime directa (la prueba específica corresponde a graphics), app o
físico. ASan leak detector desactivado: no auditoría general de memoria.
