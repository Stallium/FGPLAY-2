# Preparación dirigida select / pselect

`caller.c` sólo prepara una TU independiente con las declaraciones ordinarias
del SDK y dos nombres base explícitos. No implementa traducción. No se ha
compilado ni ejecutado; no constituye una prueba PASS. El inventario y contrato
de la cohorte propuesta están en
`output/bloque2-resume-2026-10-02/select-stdio-preparation/REVIEW.md`.

El futuro runner debe sellar el módulo real, enlazar esta TU en una dylib
privada y mantener el host CLI separado. Debe verificar imports con `nm` y
`dyld_info` antes de ejecutar hijos acotados a 15 segundos. Los nombres SDK
esperados son `select$DARWIN_EXTSN` y `pselect$DARWIN_EXTSN`; los base explícitos
son `select` y `pselect`. `fileno_unlocked` es una macro del SDK: no esperar un
símbolo que pudiera interceptarse por enlace. No reutilizar ni ampliar las
suites históricas para presentar este nuevo contrato como validado.
