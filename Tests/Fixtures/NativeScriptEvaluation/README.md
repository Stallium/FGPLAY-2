# Evaluación de scripts dentro de rb_protect

Harness técnico con MRI Homebrew real. Incluye el helper real de evaluación y el colector real de excepción; sólo las dependencias de filesystem/config/log/messagebox del bootstrap son seams explícitos. No ejecuta motor, app, juego, simulador o dispositivo.

Cobertura ejecutada con la API final de raíz:

- UTF8 español/japonés, bytes raw y filename observado en Ruby/backtrace.
- SyntaxError y RuntimeError reales; string allocation 1/2 con fallo Ruby inyectado antes de la API real.
- Contexto de propietarios std::string externo al callback de rb_protect. El caller convierte estado Ruby en throw C++ tras retorno normal de rb_protect; los destructores deben ejecutarse.
- Exception-report real con formateadores hostiles, nil, frozen y raises, manteniendo el errinfo original.
- Bootstrap real extraído: script bundled requerido/opcional, missing/empty, y config preload/postload con rutas distintas y comportamiento de diálogo definido por la API final.

Cada proceso será aislado con timeout acotado; plain y ASan/UBSan. El bootstrap MRI usa ruby_sysinit, ruby_init, ruby_options(--disable-gems -e nil) y ruby_exec_node. La fuente y el recibo se congelan antes de compilar; ninguna rama de producto se reimplementa.

Los límites explícitos serán la versión MRI del host y las dependencias stub. El antiguo test-bootstrap-policy.py con Ruby fakes se preserva como evidencia histórica, no como verificación del nuevo helper.


Las cohortes finales están en output/bloque2-resume-2026-10-03/bootstrap-tests/REPORT.md: 72 casos helper + 48 bootstrap, seis compilaciones, plain y ASan/UBSan, sin producto editado. Reproducir con directorios nuevos:

```
python3 Scripts/ios-engine/test-script-evaluation.py --workdir output/bloque2-resume-2026-10-03/bootstrap-tests/NEW-HEADER
python3 Scripts/ios-engine/test-script-evaluation.py --bootstrap --workdir output/bloque2-resume-2026-10-03/bootstrap-tests/NEW-BOOTSTRAP
```

La parte bootstrap extrae el namespace móvil completo y sustituye sólo dependencias FS/config/log/SharedState; las operaciones Ruby siguen reales. No valida caller final binding-mri ni las ABI MRI18/19/31. Cada proceso tiene timeout15s. LeakSanitizer se desactiva por MRI Homebrew no instrumentado, y los propietarios externos se verifican por constructor/destructor balanceado. El constructor Ruby inyecta rb_raise antes de las APIs reales, nunca un throw C++ dentro de MRI. Las README se actualizan después de los tests; sus versiones exactas están congeladas en cada recibo.


Delta final: bootstrap-run-2 añade wrappersNamed/Source y la allowlist opcional real (78 casos), mac-callers-run-1 añade helpers Mac/breadcrumbs/postload/rgss_main/showExc (32 casos), ambos plain+ASan/UBSan. El macro guard de rgss_main se adapta sólo a firma VALUE/self; su traducción de excepciones nativas y resets del motor quedan fuera. Reproducir Mac con --mac-callers. El test rápido test-bootstrap-policy.py se actualizó como policy-only fake de CI; no exige Homebrew MRI ni presenta fakes como ABI18/19/31 real.
