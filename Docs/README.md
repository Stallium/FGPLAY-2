# Documentación del proyecto

## Compilar y probar

- [Motor nativo para iOS](ios-engine-build.md): dependencias (Ruby, SDL, OpenAL,
  FluidSynth, ANGLE…) y cómo se construyen.
- [Compilación iOS con sesiones Ruby aisladas](COMPILAR_SESIONES_IOS.md): entrada
  canónica, empaquetado y firma.
- [iOS sin OpenSSL](FGPLAY2_OPENSSL_IOS.md): por qué la app no lleva OpenSSL y cómo
  lo quita la build.
- [Base de desarrollo iOS](ios-foundation.md).
- [Cores, host y parches de MRI](../Scripts/Support/isolated-mri-prototype/README.md):
  fuentes fijadas y recibos reproducibles.
- [Harness de gameplay](gameplay-harness.md).

Las pruebas se lanzan con `Scripts/dev/run-ios-tests.sh`,
`Scripts/dev/run-mac-tests.sh` y `Scripts/dev/run-engine-tests.py`. Un clon de
fuentes no contiene binarios compilados, cores ni material de firma.

## Cómo funciona

- [Contratos del runtime](runtime-contracts.md).
- [Mejoras del runtime y certificación del avance rápido](runtime-enhancements-13-20-29.md).
- [Matriz de compatibilidad](compatibility-matrix.md).

## Proyecto

- [Cómo se publica en GitHub](PUBLICACION.md).
- [Cómo se publica la app de Mac](PUBLICACION_MAC.md): DMG firmado y notarizado.
- [Ideas futuras](IDEAS_IOS_MAC.md).

Algunos documentos citan `output/`, una carpeta local con recibos de pruebas que
no se publica.
