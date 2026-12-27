# Inicialización protegida y ownership de RbData

Runner: `python3 Scripts/ios-engine/test-binding-initialization.py --output <directorio-nuevo>`.
Requiere Homebrew Ruby (`--ruby` configurable) y el stage v43 indicado por el runner. Cada caso es un proceso macOS descartable con timeout de20 segundos. No ejecuta apps, juegos, dispositivos ni simuladores.

Compila el header `binding-data-owner.h` exacto y extrae enum/struct RbData, customExc, constructor, initializeRubyObjects y destructor de ambos motores. La extracción del constructor identifica su firma completa para no confundir `exc{}` con el cuerpo. La lista de miembros permanece exacta; se añaden únicamente operadores new/delete de prueba para contabilizar el heap y provocar bad_alloc. SharedState y el callback cleanupComplete son stubs explícitos; el callback cambia a true exclusivamente después de retornar ruby_cleanup real. El initializer de prueba llama al método RbData real y un hook nativo: no ejecuta ni representa mriBindingInit completo.

La fixture registra raíces y define clases mediante API MRI real detrás de wrappers que inyectan rb_raise antes de la primera/séptima/última raíz o de cada clase realmente definida. Comprueba estado protegido, clase y mensaje originales, cese inmediato del initializer y eval posterior. Las excepciones nativas engine/std/unknown cruzan solamente después del retorno de rb_protect real. Comprueba dirección exacta de las12 raíces en el heap, valores Qnil antes de inicializar, GC.start/compact/verify, conservación del hash y slots, publicación retenida si cleanupComplete=false y una sola liberación tras cleanup. El rescate del heap retenido después de destruir el owner incompleto pertenece sólo a la fixture y ocurre después de morir la VM; no es recuperación de producción.

21 casos móviles y20 Mac, cada uno plain y ASan/UBSan:82 positivos. Hangup sólo existe en el initializer móvil; Mac exige su ausencia y no ejecuta un fallo artificial de una clase inexistente. Ruby errors pueden dar cleanup distinto de0: la liberación depende de complete después de retornar cleanup, no del status numérico.

Dos negativos reconstruidos añaden una llamada rb_define_class al constructor actual. El wrapper aborta la prueba con exit88 antes de invocar Ruby sin VM ni publicación. Esto discrimina una regresión de la frontera sin forzar un crash; no ejecuta un binario histórico. Diffs y SHA quedan archivados aparte de los positivos.

Límites: MRI Homebrew3.4.6; intérpretes privados1.8/1.9/3.1 y fullbindings pendientes. GC y compactación se ejecutan, pero no se afirma que cada objeto concreto se haya movido. Homebrew libruby no está instrumentada; SAN cubre fixture/código C++ extraído, con LeakSanitizer desactivado. Los builds generan un warning unused-parameter en un header de Homebrew, conservado en logs.

El intento1 conserva un crash de fixture: correctClasses consultó Hangup sin protección en Mac aunque el código fuente no lo define. El intento2 corrige esa expectativa por fuente y comprueba presencia antes de consultar. No se modificó producción.
