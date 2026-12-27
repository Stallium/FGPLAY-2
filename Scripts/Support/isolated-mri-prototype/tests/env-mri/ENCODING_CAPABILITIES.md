# Encoding19: fixture cargable y expectativas

`encoding-capabilities.rb` define `RPGMREncCapabilities.run(owner, mode, expected_defaults=nil)` y retorna la tuple inicial `[default_external.name, default_internal && default_internal.name]`. Cargada mediante eval no se ejecuta sola; el trailer se ejecuta únicamente como script principal. Es fixture técnica Ruby1.9, sin ENV mutations, assets, files ni red.

## Modo session

Exige nueve `require enc/...` devuelvan false en su **primera** llamada: encodings/transcoders deben estar estáticamente inicializados y provided, sin cargar otra imagen/archivo. Segunda llamada también false. Encodings: UTF16LE/BE, UTF32LE/BE, Shift_JIS, ISO8859_1; transcoders utf_16_32/single_byte/japanese_sjis. Un LoadError se registra como ENC_PACKAGE_MISSING y se vuelve a raise; no skip ni normalización.

Comprueba Encoding.list nombres únicos y presencia de siete canonicals, find con nombre/casefold, constantes y aliases concretos de source1.9. Windows1252 procede de réplica ISO8859_1 y aliasCP1252; UTF16BE aliasUCS2BE; UTF32 aliasUCS4LE/BE. **SJIS aliasWindows-31J**, no Shift_JIS: se comprueba esa distinción y CP932.

Cuatro ciclos de siete conversiones: UTF8 cafe-acute +Euro a UTF16/32 ambos endians y Windows1252; UTF8 Japanese あい a Shift_JIS; UTF8 cafe-acute sinEuro a ISO8859_1. Los bytes se construyen con arrays ASCII-only del script, no dependen de codificación del archivo. Aserciones de bytes exactos, encoding destino, validez y roundtrip UTF8;56 strings retained y GC al finalizar cada ciclo.

Errores esperados: UTF8 malformedC3/28, UTF16LE byte incompleto41 y Shift_JIS lead82 incompleto→Encoding::InvalidByteSequenceError; EuroUTF8→ISO8859_1→Encoding::UndefinedConversionError; find nombreinventado→ArgumentError. No basta que algo raise: exige clase correcta.

## A/B y defaults

Antes de A/B se exige que Encoding::RPGMRCapabilitySessionOwner no exista. Al acabar conserva strings bajo Encoding::RPGMRCapabilityRetainedStrings, pone marcaowner y cambia default_external a otra codificación y default_internal aUTF8. Devuelve tuple **inicial**, anterior a esa mutación.

El host técnico debe copiar metadata A a memoria permanente antes de cleanup; nunca conservar VALUE/stringptr Ruby de A en B. B llama `run('B','session', tupleCopiadaA)` y exige defaults iguales a baselineA y marcaA ausente, además de repetir todos los checks/conversiones/errores. No se adivina locale/defaults. B sin expected_defaults falla explícitamente. El reset de defaults y de marca demuestra más que repetir lookups en la misma VM. Esta ramaB se ejecutó posteriormente en v18, después de semánticas ENV+14 reentry PASS y con gates A/B de descarga del harness propio; resultados al final.

## Oracle existente Mac19

[Receipt](../../../../../output/env-native-tests/encoding19-fixture-baseline/receipt.json):139 checks PASS, exit0, ninguna package missing, nueve requires initial=true (carga lazy de bundlesoriginales), repeats=false. El modo oracle registra ese lazyload; **no prueba provided-estático del modo session**. Defaults iniciales US-ASCII/nil con LC_ALL=C. Sólo subprocesso descartable con entorno mínimo; ninguna nueva session image, app/juego/sim/device para este oracle.

El oracle prueba siete targets y aliases, no afirma testear cada encoding/transcoder de todo el package fuente. B tampoco se probó por proceso nuevo en ese oracle; requiere futura integraciónA/B. Los SHA fixture/validator/lib preservados en receipt. Sourcefiles `.c` de encodings19 fundamentan aliases; packages no disponibles se registrarían como fallo sin normalizar.

## Estado nuevo core19 v16

La ejecución autorizada v16 se detuvo **antes de esta fixture** durante coreoptions '-e': constantsalreadyinitialized warningsencdb y transcoder universal_newline registered dosveces, ArgumentError seguidoBUGsegmentationfault/exit134. [Recibo preservado](../../../../../output/env-native-tests/mri-v16-reentry19/receipt.json). No ENVsemantics complete, no14reentry y ninguna capabilitiesA/B ejecutada. Root corrige personalmente; ninguna versión posterior se ejecuta sin su aviso. SimuladorF4AA apagado. No se atribuye oraclePASS a corev16 ni promoción.

## Resultado v18

[Semánticas +14 reentry](../../../../../output/env-native-tests/mri-v18-reentry19/receipt.json) PASS,15 procesos/30 VM. Después, [capabilities A/B](../../../../../output/env-native-tests/mri-v18-encoding19-capabilities/receipt.json) PASS en2 VM:298 checks,18 requires iniciales false y ninguna warning de constantes/transcoder duplicado. A yB muestran baseline US-ASCII/nil, B sin marcaA; cada sesión completa conversiones, errores exactos yGC con strings retenidos.

`encoding-fixture-host.c` deriva del host ENV real mediante cambios de fixtureload/run y copia caller-owned de defaultsA, sin alterar cleanup/resource/signal/unload gates ni restaurar ENV. `encoding-run.py` congela inputs, exige los gates ydos descargas dlclose0/NOLOAD0/dyldRubyImages0, timeout30s, apaga sóloF4AA. [Diff](../../../../../output/env-native-tests/encoding-host-source.diff). Core19 SHA `e1c66d86ada1a16aef826d0d8e5d876a1d47db0f1baeaf5b74846483b6af9c57`.

Este PASS no comprueba contadores de liveness de guards, memoria de larga duración ni todas32 unidades; tampoco bindings/EngineHost/app/dispositivo. Los fallos v15c/v16 se conservan en sus recibos.
