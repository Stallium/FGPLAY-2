# Controlador privado + carga nativa sellada: MRI37

Cohorte separada; no cambia fixtures ni recibos MRI35. Controlador CPP6da8ac70… / H1b8abbb4…, config `privateDynamicLoading=true`, callbacks reales host dlopen/dlerror. Estado dinámico0 antes begin,2 antes/después ejecución Ruby,3 tras retire o rollback preRuby y antes unload; quarantine conserva2.

Ocho procesos MRI: normal y at_exit-error en18/19/31; extra-lease y TIME locale inválida sólo31. Conserva gates de completion/pending/leases, transferencia FD y retirada del pase35. El controlador real hace inicialización/sellado/destrucción dinámica; shim C sólo delega y captura token real broker para la lease extra.

La fixture Ruby hace require real de zlib/stringio/strscan y una operación breve de cada builtin, y comprueba que en 31 no existe openssl (FGplay 2 no compila esa extensión). Después requiere dos archivos existentes `harmless_fixture.bundle` y `.so`; ambos deben dar LoadError con el texto de política `native libraries are disabled`, no un simple archivo ausente/Init ausente. Registra ambos rechazos en archivo sintético. Host verifica que ninguno se mapea y que no existe marcador de constructor antes/después Ruby y antes unload.

El target es una dylib fixture real y sin dependencias Ruby, con constructor que crea un marcador. Un proceso separado, sin MRI, la carga mediante libc host y verifica marcador: control de que el archivo es cargable y el constructor observable. No cuenta como VM/caso de lifecycle; no carga bibliotecas del usuario.

Fuentes frozen, hashes receipt/core/controlador/broker, link y compilation records preservados; Werror macOS y objetos simulador separados. F4AA debe iniciar Shutdown, uso exclusivo autorizado, fail-first y shutdown final. Ninguna app, juego, binding o dispositivo físico.

Límites: require de dos rutas nativas concretas, tres builtins y la ausencia de OpenSSL en 31; no todos los importadores/plugins ni Fiddle o librerías arbitrarias. No ABI de bindings. Negativo retiene su imagen y sale proceso sin teardown/retry. No se interpreta este pase como promoción de producto o compatibilidad total de juegos.
