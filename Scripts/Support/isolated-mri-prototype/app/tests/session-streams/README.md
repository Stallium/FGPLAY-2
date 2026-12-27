# Session streams: native real-module tests

```sh
python3 Scripts/Support/isolated-mri-prototype/app/tests/session-streams/run.py --output output/session-streams-unique
```

Diez casos plain y ASan/UBSan usando CPP/header reales, pipes y std::thread. Proceso descartable por caso,15s máximo; archivos std0–2 propios y reporter preservado. Compara FD/señales/máscara/altstack/archivoajeno/bytes/offset/flags; no restaura globals para ocultar cambios. Compila además tres objetos C++14 Werror (Mac/iOS/sim). Sólo nativeCLI macOS; ninguna ejecución app/MRI/juego/device/sim.

Resultados y límites: output/bloque2-resume-2026-10-03/session-streams/RESULTADOS.md. No reusar output existente. La fixture no inyecta thread-create failure ni finish reentrante; las llamadas de propietario son seriales. LeakSanitizer desactivado.
