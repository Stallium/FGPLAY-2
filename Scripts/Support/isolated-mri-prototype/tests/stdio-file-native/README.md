# FILE regulares de una imagen: fixture nativa

Compila el adaptador real fijado por SHA, un caller TU separado con headers
Darwin y un host CLI. No ejecuta MRI, app, juego o dispositivo. El caller usa
referencias asm explícitas a `fopen`/`fdopen` base y `DARWIN_EXTSN`, por lo que
los aliases del SDK no pueden omitir una rama sin detectar el import.

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/stdio-file-native/run.py \
  --output output/bloque2-resume-2026-10-02/stdio-file-native/NUEVA-CARPETA
```

El runner rechaza destinos existentes y fuentes que difieran de los pins
asignados. Conserva fuentes, logs, comandos, imports/exports y recibo. Compila
adapter/caller/host como tres objetos independientes con `-Werror` en cada
variante. El control negativo usa fuentes archivadas de `dynamic-run-1` y
espera exit 86 al demostrar un FILE ordinary `fdopen` no volcado por
`fflush(NULL)`. El control verifica también que el contenido sí llega a disco
al cerrar explícitamente ese FILE.

Los positivos plain y ASan/UBSan comprueban ambas formas de fopen/fdopen,
flush-all sólo de streams propios, FILE buffered del host intacto, fclose,
freopen regular válido/fallido, propiedad del FD al fallar fdopen y cierre/
flush de FILE restantes al destruir. `proc_pidinfo` comprueba el conteo exacto
de descriptores; `fcntl` comprueba EBADF de cada FD transferido ya cerrado.

Cada variante incluye 32 intentos de flush-all y fclose concurrentes, con
el host sosteniendo el lock del FILE del invitado y barreras de condición
antes de liberarlo. No hay sleeps. Ambos workers se unen antes del dispose.
Esta fixture no instrumenta ni promete un orden preciso del pin interno y
no valida doble fclose concurrente, uso tras fclose, todos los demás
creadores de FILE ni motores en ejecución.
