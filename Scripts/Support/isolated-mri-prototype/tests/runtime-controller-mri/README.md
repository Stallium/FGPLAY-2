# Controlador privado real sobre MRI35

Harness dirigido que compila `app/session-runtime.cpp` sin modificarlo (pins eecc85d3… / c5cd0e75…), verifica Werror macOS y enlaza el host de prueba simulador mediante un shim C++ de delegación C. Broker real C compilado separadamente con rename **únicamente** de begin: el wrapper reenvía el retorno intacto y conserva el token para el worker HOST de prueba. No añade getters privados o API de prueba al producto.

El controlador real recibe la imagen fijada, ENV explícita del escenario+LANG=C, default TZ GMT-2, locale C y tres FD nuevos >=3. Hace begin y retire/rollback; el host existente sólo inicializa/evalúa/limpia MRI y llama dlclose cuando canUnload=true. No usa la disposición manual del runner anterior.

Casos: normal y at_exit-error en18/19/31 (status0 y1 respectivamente, completion1/pending0, retiretrue, transferenciatrue incluso despuésSTDIOdestroy, descriptor original EBADF, unload); en31 además extra-lease (cleanup1/EBUSY/completion0 → retirefalse, quarantine, ningún teardown/unload/retry) y TIME locale inválida preRuby (beginfalse, rollbackretired/canUnloadtrue, completion0/pending0, transferencia sigue true, FD cerrados sin cierrecaller, máscara/altstackpropietario restaurados, leases0, unload).

Una VM por proceso. Parar al primer fallo y conservar evidencia. No apps/juegos/dispositivos. Se exige autorización explícita, receipt built/hashes fijados y F4AA inicialmente Shutdown; apagarlo al terminar. Los controles de libc/proceso permanecen en host; no se restaura ENV/STDIO/TZ/locale global.
