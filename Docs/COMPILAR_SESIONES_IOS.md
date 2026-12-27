# Compilación iOS con sesiones Ruby aisladas

Las entregas de desarrollo 0.1.0 (52–58) usan el host permanente y tres módulos privados MRI
1.8/1.9/3.1. El punto de entrada es
[`build-session-app.py`](../Scripts/ios-engine/build-session-app.py). Prepara una
copia nueva, aplica los parches versionados, congela las entradas, compila primero
app/host y después los bindings contra ese host exacto, y verifica el paquete.
El proyecto Xcode original conserva también el backend anterior: compilarlo
directamente no reproduce esta entrega.

## Entradas

- Xcode/SDK y herramientas indicados en el recibo de compilación.
- Dependencias nativas verificadas de `.build/ios-engine`.
- Cores privados construidos con
  `Scripts/Support/isolated-mri-prototype/build.py`, con su `receipt.json`,
  archivos de entrada y hashes conservados. El directorio del core debe
  corresponder al SDK elegido; el builder de bindings comprueba ABI y símbolos.
- Directorios **nuevos** de snapshot y salida. No reutilizar un BuildDB anterior.
- Bundle principal `com.alvarito.rpgmakerrunner.ios` o Audit
  `com.alvarito.rpgmakerrunner.sessionaudit`, y número de build explícito.

Ejemplo parametrizado desde la raíz del repositorio:

```sh
python3 Scripts/ios-engine/build-session-app.py \
  --snapshot "$SESSION_SNAPSHOT" \
  --output "$SESSION_OUTPUT" \
  --engine-artifacts "$PWD/.build/ios-engine" \
  --device-core "$DEVICE_CORE" \
  --platform iphoneos \
  --bundle-identifier com.alvarito.rpgmakerrunner.ios \
  --build-number "$BUILD_NUMBER"
```

Para añadir simulador, proporcionar `--simulator-core "$SIMULATOR_CORE"` y otro
`--platform iphonesimulator`. Usar un número nuevo para una entrega nueva.
`BUILD_NUMBER` debe ser un entero positivo elegido para esa entrega; publicar
commits no reconstruye ni renumera automáticamente las apps ya instaladas.
El recibo `receipt.json` acredita compilación; cada
`packaged/<sdk>/receipt.json` acredita empaquetado. Ninguno acredita ejecución.
`full-inputs-before.json`, `full-inputs-after.json` y `frozen-inputs` permiten
comprobar las fuentes utilizadas, incluidos los cambios locales no confirmados.

## Firma y actualización

[`sign-session-delivery.py`](../Scripts/ios-engine/sign-session-delivery.py)
requiere un paquete verificado, perfil, entitlements, certificado y UDID
explícitos. Firma una copia nueva y comprueba que el original no cambió.

```sh
python3 Scripts/ios-engine/sign-session-delivery.py \
  --package "$SESSION_OUTPUT/packaged/iphoneos" \
  --profile "$PROVISIONING_PROFILE" \
  --entitlements "$APP_ENTITLEMENTS" \
  --certificate "$SIGNING_CERTIFICATE_SHA1" \
  --device "$IPHONE_UDID" --device "$IPAD_UDID" \
  --output "$SIGNED_OUTPUT"
```

La principal conserva CloudKit y su grupo compartido de llavero. No sustituir su
perfil por el wildcard de Audit. La firma actualiza la huella de los binarios
firmados y conserva la identidad de fuentes y el recibo del paquete sin firmar.

Antes de actualizar: respaldo recuperable y comparación de inventarios. Instalar
sobre el mismo bundle ID, sin desinstalar. Después, comprobar versión instalada,
inventario y hashes de datos personales antes del primer arranque. Principal y
Audit tienen contenedores distintos: actualizar una no actualiza ni traslada la
biblioteca de la otra.

## Validación

Las pruebas
sintéticas ejecutan el motor real; la aceptación jugando cada título en cada
dispositivo corresponde al usuario. No extrapolar sus mediciones de simulador a
FPS, batería o calidad de audio en hardware.
