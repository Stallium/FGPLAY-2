# Frontera nativa de carga dinámica

Prueba el módulo real sellado, con TU caller independiente que importa dlopen/dlerror ordinarios. Host permanente separado proporciona libc real; linkage local se verifica antes de cualquier llamada. Dos hijos macOS: plain y ASan/UBSan, límite externo15s. No MRI, app, simulador, dispositivo ni juego.

Diez casos por hijo: preinit, initialize inválido/retry, libSystem bootstrap owner+dlsym, rechazo de otra imagen existente/RTLD_GLOBAL/path no literal, peer bootstrap+EPERM, seal, rechazo16combinaciones selladas, peer sellado+aislamiento error, carga libdl legítima del host, joins/destroy/NOLOAD/FD/STDIO/kernel intactos. Condvar controla pending errors, sin asserts por sleep. Un DSO fixture propio crea marker sólo cuando lo abre el host después de seal.

Error privado se consume una vez con errno preservado. El fallback sin error privado llama host dlerror; no se promete conservar un error nativo pendiente del mismo hilo. Se verifica independencia MAIN/peer real. No se prueba concurrencia de destroy con callers activos porque el contrato exige quiescencia externa previa.

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/dynamic-loader-native/run.py \
  --source Scripts/Support/isolated-mri-prototype \
  --output output/bloque2-resume-2026-10-02/dynamic-loader-native/boundary-run-1
```

El runner exige los SHA root actuales, sella inputs antes de compilar y conserva el primer fallo. Objetos C11/O2/Wall/Wextra/Werror se compilan para macOS/iphoneos/iphonesimulator; iOS no se ejecuta. No modifica runtime ni bibliotecas originales.
