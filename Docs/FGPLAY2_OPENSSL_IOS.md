# iOS sin OpenSSL

La app de iPhone y iPad no incluye OpenSSL.

## Por qué

- La única vía que lo metía en la app era la extensión `openssl` de Ruby 3.1, que
  la receta de dependencias nativas compila dentro de `libruby.3.1-ext.a`
  (`--with-openssl-dir`). Ruby 1.8 y 1.9 no tienen esa extensión.
- La licencia dual OpenSSL/SSLeay de la serie 1.1.1 no es compatible con la GPL, y
  esa serie no tiene soporte desde septiembre de 2023.
- `digest` de Ruby 3.1 (MD5, SHA1, SHA2, RMD160) usa sus propias implementaciones y
  no depende de OpenSSL.
- El HTTP nativo (`HTTPLite`, en `src/net/net.cpp` y `binding/http-binding.cpp`) se
  compila sin `MKXPZ_SSL`: una URL `https://` lanza «Failed to create HTTP client
  ('https' scheme is not supported)».
- Ningún juego probado hace `require 'openssl'` ni usa `OpenSSL::` o `Digest::`. Si
  un juego Ruby 3.1 lo pide, recibe `LoadError`, que la capa de compatibilidad
  (`platform_compat.rb`) convierte en `false`, igual que en Ruby 1.8 y 1.9.
- Sin OpenSSL desaparece también el arranque especial que su detección de CPU
  necesitaba en dispositivo.

## Cómo se construye

- `Scripts/ios-engine/bootstrap-native-deps.sh` edita la receta fijada de dependencias nativas:
  - quita la receta de OpenSSL y su dependencia en `deps-core` y en Ruby 3.1;
  - configura Ruby 3.1 con `--with-out-ext=…,openssl`;
  - lee entera la lista de extensiones de `exts.mk`;
  - `verify_tree` falla si queda `libssl.a`, `libcrypto.a`, `include/openssl` o
    `Init_openssl`.
- `Scripts/Support/isolated-mri-prototype/build.py` no enlaza `libssl.a` ni
  `libcrypto.a`, rechaza un `libruby.3.1-ext.a` con objetos `ossl*`/`openssl*` y
  escribe `"openSSL": "none"` en el recibo.
- `build-bindings.py` exige ese campo y falla si una imagen Ruby enlazada define
  símbolos `OPENSSL_`, `SSL_`, `EVP_`, `CRYPTO_`, `ossl_` o `Init_openssl`.
- `project.yml` no enlaza `-lssl` ni `-lcrypto`.
- Las dependencias se construyen con `Scripts/dev/build-ios-deps.sh` en
  `~/FGplay2Work/EngineBuild` (fuentes y objetos) y `~/FGplay2Work/ios-engine`
  (artefactos).

Una app compilada así no tiene en sus binarios Mach-O cadenas `OpenSSL <versión>`
ni símbolos de OpenSSL.

## Si un juego lo necesitara

`OpenSSL::Digest` se puede cubrir con un shim Ruby sobre `digest`, que sigue
disponible. Para cifrado real habría que compilar con OpenSSL 3.5 LTS
(Apache-2.0, compatible con GPLv3).

## Mac

Los helpers del motor de escritorio (`ThirdParty/mkxp-z`) tampoco llevan OpenSSL:

- `HTTPLite` usa el mismo `src/net/net.cpp` que iOS: https va por
  `src/net/net-apple.mm` (`NSURLSession`, TLS del sistema, con validación de
  certificados); http, por el cliente sin cifrado.
- La receta (`macos/Dependencies/common.make`) ya no compila OpenSSL, y Ruby 3.1
  se configura con `--with-out-ext=…,openssl`. El proyecto de Xcode no enlaza
  `libssl.a` ni `libcrypto.a` ni define `MKXPZ_SSL`.
- `Scripts/build_mkxp_helpers.sh` borra OpenSSL de una caché de dependencias
  antigua antes de compilar y falla si un binario del helper tiene símbolos de
  OpenSSL o enlaza `libssl`/`libcrypto`.
