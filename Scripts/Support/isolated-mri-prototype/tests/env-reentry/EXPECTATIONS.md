# ENV reentrada: expectativas revisables por dialecto

Estado: fixture preparada; sólo se ejecutaron oráculos **Mac baseline existentes** mediante ruby-validators/ruby y las libruby de BuildArtifacts. Ninguna nueva imagen session MRI, app, juego, simulador o dispositivo fue ejecutada. El harness MRI existente y runtime/core no se modificaron.

Fixture Ruby1.8-compatible. Para integración futura puede cargarse como fuente y llamar `RPGMREnvReentry.run('CASE')` mediante eval protegido; el trailer sólo ejecuta cuando se usa como script principal. Cada caso reinicia ENV con tres claves propias. El oracle corre un subprocesso descartable por caso, con entorno host mínimo sin secretos heredados. ENV.clear/replace sólo modifica ese hijo.

## Expectativa de seguridad nueva vs observación legacy

| Caso | Expectativa mínima nueva | Qué comparar por dialecto |
|---|---|---|
| select-normal | pares correctos, no excepción | Resultado Array en1.8; Hash en1.9/3.1. |
| select-clear/refill | no UAF, corrupción ni crash; snapshot previo a yield conserva las tres entradas si root adopta ese contrato | Legacy itera char** vivo y no es un oracle seguro de conjunto visitado tras mutar. snapshot_visit=false y abort se preservan como negativos, no se fuerzan a PASS. |
| select-nested | select anidado de sólo lectura y GC seguro, ambos retornos correctos | Clase de resultado por dialecto; sets ordenados, sin imponer orden de hash. |
| each-exception / each-break | excepción/break salen del iterador; una callback; mutación callback persiste; runner externo puede continuar sin estado nativo corrupto | each_pair/key/value; Signal class propio y BREAK_OK; no contar ausencia de crash solamente como aceptación. |
| each-refill | each_pair/key/value conservan snapshot pese a clear/refill128 y GC | Legacy ya snapshot Ruby por método; visitas3 observadas en las tres versiones. |
| coerce-key | to_str vacía/rellena ENV y GC; get ve valor de la clave convertida después del callback | No conservar puntero a entrada que callback pueda liberar. |
| coerce-value | value.to_str consulta otra clave, muta String key, modifica ENV y GC; key mutada recibe ASSIGNED | `ENV.send(:[]=,key,value)` retorna string convertido, no necesariamente objeto value original. Emisión result_is_original es observación, no assert igualdad. |
| coerce-nested-get | consultas anidadas no corrompen valores, incluso si getenv privado usa buffer TLS reutilizable por hilo | Strings Ruby deben copiarse antes de siguiente get. |
| gc-finalizer | snapshot GC-owned permanece válido cuando finalizer cambia ENV durante yield | Cobertura exige finalizer=exercised. No aceptar no_observed como PASS. Fixture actual encola32 objetos dentro del primer yield; 31 callbacks1.8 y32 callbacks1.9/3.1 observados. Conteo exacto no es contrato. |
| bulk-invalid | NUL rechazado por ArgumentError; to_str reentrante efectivamente ejecutado; no NUL truncado ni cambio ENV host | replace/update pueden dejar estado local parcialmente modificado; no imponer atomicidad ni mismo orden across dialects. Hash1.8 deja otro subconjunto previo al fallo. |
| legacy-return | preserve class/error/return semantics | delete missing bloque retorna nil1.8/1.9 pero BLOCK_VALUE3.1; fetch IndexError1.8, KeyError1.9/3.1. update block se llama también para clave nueva old=nil1.8/1.9, sólo conflicto3.1. |
| bounded-stress | 12 iteraciones, each_pair snapshot, clear/refill64, nested select sin mutation, GC; termina bounded | Una sola VM/proceso oracle. No prueba estabilidad de41VM, malloc-zone, threads/TLS de unload. |

Para root: escoger explícitamente semántica snapshot-before-yield para select mutante elimina fallo raw sin fingir paridad con su comportamiento indefinido previo. Métodos ordinarios y legacy return/class sí tienen oracle discriminante y deben conservarlo. Si GC/finalizer puede ejecutar mientras se construye el snapshot antes del primer yield, se necesita seguridad también durante esa construcción; estas fixtures ejercitan el callback, no prueban toda ventana interna de allocator.

## Oráculos ejecutados y evidencia

[42 procesos baseline](../../../../../output/env-native-tests/reentry-local-oracles/receipt.json): 41 completados exit0, Ruby1.9 select-refill abortó(-6) con `[BUG] Segmentation fault`, frame CFUNC select. Es fallo preservado, no aprobación. Ningún timeout. select-clear visita1 en1.8/1.9/3.1; refill visita1 en1.8/3.1 y abort1.9. select normal y los casos each/coerciones/bulk/legacy/stress completaron. Observaciones PROPERTY false no se normalizan.

[3 procesos suplemento finalizer](../../../../../output/env-native-tests/reentry-finalizer-supplement/receipt.json): 3 completados exit0, callbacks reales en los tres; gc.snapshot_visit=false en todos. El primer lote no observó finalizer1.8: se conserva gap histórico, y la fixture fue refinada en un nuevo lote sin sobrescribirlo. No se repitió select-refill que abortó. Versiones **realmente observadas**:1.8.7 /1.9.3 /3.1.3; filenames dylib1.9.1/3.1 expresan ABI, no patchlevel.

SHA libs baseline:

- Ruby1.8 ae5b70744594324dba19ea86ab7aae1bb973f5b38f72c3577ae4aeeaea2c9959.
- Ruby1.9 6b479f59bbfa9772a674ec30215245731470488df9a96616fc73c4a704af74d8.
- Ruby3.1 a30484affade51ba5ab7b1acc77ed7387d50f40b88b92eb3a6806894ba674dbe.
- Validator0d7ae8c56e393dde455076c528f0d43b56c10c2b250ca797eeac50ddce7a5656.

Todos conservaron bytes antes/después. Cada lote congela fixture/runner con SHA y logs raw separados. Las extensiones de inicio originales pueden cargarse desde caches locales existentes; no se considera build hermético ni replica de nuevos cores puros. No se usan sus resultados para aceptar unload/allocator-zone de MRI nueva.

## Ejecución futura (requiere coordinación API/core congelados)

`oracle.py` usa deliberadamente baseline BuildArtifacts, nunca descubre nuevos dylibs. Se puede seleccionar `--cases` y `--variants`, output nuevo obligatorio y timeout8s por hijo. Exit del runner0 significa recibo observado/pins estables, **no** que todos los casos son correctos. Receipt conserva estados failed-or-crashed y properties false. Integración positiva futura debe exigir casos completos, propiedades acordadas, cobertura real y gates de recursos del harness de aislamiento, sin tragar excepciones o crashes.

## Decisión posterior de root: conservar contrato MRI31

La primera prueba v15c comprobó que MRI31 select ya utiliza snapshot de **claves Ruby**, seguido de lectura actual de valores y omisión de borrados. No hay recorrido raw equivalente a los inseguros18/19. Root decidió conservar esa semántica existente, fundamentada en hash.c y el oracle anterior, en lugar de extender whole-entry snapshot a31. Esta decisión sustituye la expectativa general de snapshot de todas las entradas indicada arriba para31.

La fixture actual exige aserción exacta `select.mutation_contract`: clear/refill31 visita y devuelve exclusivamente K_A=A; nestedselect sin mutación mantiene tres pares. En18/19 mutantes exige los tres pares del snapshot nuevo. Para GC/finalizer31 exige exactamente A/B (C borrada después de primer yield);18/19 los tres originales. La nueva propiedad se llama `gc.mutation_contract`. No se ignoran PROPERTY false: el recibo fallido previo permanece intacto y se ejecuta una cohorte nueva con el contrato explícito por dialecto. Class(Array18/Hash19+), strings retenidos, break/exception y demás properties siguen igual.
