# Creación de descriptores y procesos: contrato del candidato

Dentro de la imagen Ruby, 0–2 identifican canales privados. Un open/pipe/socket
del sistema puede devolver uno de esos números si el host cerró un canal propio.
El caller confundiría entonces un archivo o conexión nuevos con STDIN/OUT/ERR
privados. El candidato normaliza los resultados de open, openat, pipe, socket y
accept a números >=3 antes de entregarlos, conserva CLOEXEC y cierra los recursos
recién creados si no puede promoverlos. openat/accept toman prestado el descriptor
privado cuando su argumento de entrada es lógico; no mantienen el mutex durante
la llamada bloqueante.

Fopen usa primero libc para conservar validación de modo y flags. Si obtiene un
FD bajo, crea un FILE nuevo con fdopen sobre un duplicado >=3 y cierra el original
antes de publicarlo. No vuelve a abrir el path ni trunca dos veces. Para un FILE
ya publicado, freopen no sustituye su dirección ni toca campos internos de libc:
un resultado bajo se cierra y se comunica ENOTSUP como fallo de reapertura.

Las sesiones embebidas de este perfil no son dueñas del proceso de la app ni de
un subsistema de procesos hijos. fork, exec y popen/pclose se rechazan con ENOTSUP
antes de leer argumentos opcionales o invocar libc. Esto se aplica al prototipo
de iOS, no cambia los helpers externos que pueda lanzar el host de macOS. Los
símbolos son locales ocultos; se verifican los imports y exports del enlace.

## Límites de propiedad

La promoción sucede después de la asignación del kernel: NO es atómica y puede
ocupar brevemente un slot OS vacío. El host no debe operar ni reutilizar desde
otro hilo un slot que ha dejado cerrado durante esa operación. No se guardan ni
restauran sus descriptores. Un descriptor abierto que pertenece al host no se
promueve ni se toca por crear un recurso nuevo.

Esto no es un sandbox para descriptores arbitrarios ni un registro general de
todos los FD de la sesión. Close/reuse concurrente de un FD ajeno sigue fuera
del contrato. Las bibliotecas que permanezcan en otras imágenes usan sus
entradas de libc, y la lista de APIs cubiertas se limita a los imports auditados.
Funopen en la imagen actual corresponde al constructor de los cookies privados;
no se anuncia cobertura genérica de tmpfile u otros creadores FILE no enlazados.

Las pruebas nuevas usan procesos hijos propietarios de sus archivos y canales,
con reporter >=3, y tráfico loopback sólo entre endpoints del propio fixture.
Miden estado al retorno, no ausencia de exposición transitoria en el kernel.
Se ejecutan sin app, juego, partida ni dispositivo físico. La compilación MRI
v31/v32 es anterior a estos cambios. La v33 sí los incluye y pasa la regresión
pura de seis VMs; v34 compila para dispositivo, sin ejecución física.

- [Imports auditados](../../../output/bloque2-resume-2026-10-02/stdio-creators-v31/README.md)

## Evidencia aceptada

- [Creadores y FILE](../../../output/bloque2-resume-2026-10-02/stdio-creators-native/promotion-run-3/RESULTADOS.md):5853 checks plain y5853 ASan/UBSan, host slots cerrados uno a uno y todos, modo/alias contra libc, native-pipe EMFILE y fallo de promoción con array intacto. Dos fallos previos del fixture conservados.
- [Rechazo de procesos](../../../output/bloque2-resume-2026-10-02/process-boundary-native/RESULTADOS.md): plain/SAN, sin hijos ni cambios de host;59 símbolos comprobados.
- [MRI v33](../../../output/bloque2-resume-2026-10-02/private-time-mri/v33-creators-regression/RESULTADOS.md):1484 checks TIME y336 STDIO en A/B18/19/31; quiescencia, recursos y seis descargas. No repite la matriz nativa de creators dentro de MRI.

La v34 de dispositivo tiene recibo SHA
`8cf103b344cdf38b373112f016d66986bfad783b5dda6fc55267604892eb4e91`:18/19/31
con18 gates de enlace totales, incluyendo tiempo y el CPUID de OpenSSL, que ya no existe. No se instaló.
