# FileInt técnico con MRI real

El runner congela las fuentes y extrae sin cambios FileInt (factory/read/close/load), callbacks SDL→PHYSFS, wrappers typed/private-data y loadScriptArchive. Se registra el prefijo real FileInt; no se registra todo Kernel/File/Dir ni el Marshal UTF8 hook del motor. Marshal es el real de MRI3.4, salvo casos de excepción explícitos.

Seams: estructura SDL compatible con los campos usados, SDL_strlcpy bounded y error TLS, backend PHYSFS en memoria, openReadRaw, SharedState, parse opcional de int. No filesystem de usuario ni IO real de juegos. Cada hijo usa MRI bootstrap completo, plain o ASan/UBSan.

Se distingue cierre inmediato del handle en ensure de liberación del RW por GC/destructor. Los ports directos se retiran con setPrivateData(NULL) real; los loaders pueden mantener un wrapper conservador hasta cleanup. No se fuerza GC para alegar ausencia de leaks. NoGVL se observa realmente en el callback moderno, sin probar concurrencia de close del mismo port. No valida MRI18/19/31 ni apps/sim/dispositivos.
