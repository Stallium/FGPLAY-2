# HTTP binding lifetime — real MRI / fake HTTP

El runner congela ambos http-binding.cpp y extrae el intervalo exacto `VALUE stringMap2hash` hasta antes de `VALUE json2rb`. Las funciones GET/POST/post_body y conversión de respuesta proceden de producción. Los macros binding-util, helpers de strings y backend HTTP son shims explícitos; MRI es el Homebrew real 3.4.6, no el Ruby embebido de la app. El backend no hace ninguna operación de red.

`--prepare-only` congela entradas y crea la extracción sin compilar ni ejecutar el binding. La implementación validada incluye HTTPTransaction/rb_ensure. Ejecución realizada:57 casos ×2 motores ×plain/ASanUBSan =228PASS; evidencia en output/bloque2-resume-2026-10-03/http-binding-lifetime/real-mri-run-2.

Casos planeados por cada GET/POST/post_body: respuesta/status/headers/UTF8, error engine/std/unknown, exception Ruby durante respuesta, coerciones que elevan antes de acceder al backend, Thread#raise/kill con el backend bloqueado, y mutación de strings/hashes + GC/compact durante no-GVL. La barrera entered/release evita depender de sleeps para modificar argumentos. Timeout nativo5s y por hijo20s.

Los contadores request/response verifican instancias vivas al salir. El runner añade sólo operator new/delete específicos test-only a la clase HTTPTransaction para contar su asignación/liberación; conserva el source exacto sin instrumentar y diff. Ningún assert inicial exige semántica de cuerpo HTTP binario o cpp-httplib/OpenSSL no cubierta por el backend real actual.

La fixture aborta si trabajo backend posee GVL o si las APIs Ruby de conversión interceptadas se invocan sin GVL. No se ejecuta el código viejo que ya forma respuestas dentro de no-GVL como control inseguro.

`--control-nogvl-response` crea sólo un control reconstruido con formResponse en el callback no-GVL; GET normal de ambos motores debe salir86 antes de API MRI. Diff y fuentes exactas se archivan. La precondición negativa devuelve86 en vez de provocar crash. No es un artefacto histórico ni ejecuta Ruby sin GVL.
