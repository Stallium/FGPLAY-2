# Semantica de clases RGSS Ruby 1.8.1

Fixture tecnica ASCII, compatible con sintaxis Ruby 1.8 y sin stdlib. No carga juegos, archivos personales ni partidas. Ejecutar una sola vez por VM nueva: las constantes y los callbacks son deliberadamente persistentes durante la fixture.

Procedencia: [Ruby v1_8_1 eval.c](https://raw.githubusercontent.com/ruby/ruby/v1_8_1/eval.c), `NODE_CLASS`, lineas 3445-3468, salta a `override_class` cuando cambia el padre y publica una clase nueva con `rb_const_set`. [Ruby v1_8_7_374 eval.c](https://raw.githubusercontent.com/ruby/ruby/v1_8_7_374/eval.c), lineas 3862-3873, lanza TypeError en ese caso. La fixture exige el contrato antiguo; un MRI moderno sin ese cambio debe fallar.

Invocacion para un ejecutable MRI18 **ya disponible y corregido**:

```sh
"$MRI18_EXECUTABLE" Tests/Fixtures/LegacyRubySemantics/legacy_class_semantics.rb
```

Para el harness privado que evalua texto dentro de `rb_protect`, usar los bytes completos de `legacy_class_semantics.rb` como fuente y su ruta como filename; no necesita `require`. Exigir estado de evaluacion cero y salida exacta `PASS legacy_class_semantics checks=32` seguida de newline. Tambien publica `$legacy_class_semantics_checks == 32`. No generar un ejecutable ni construir un core como parte de la preparacion de esta fixture.

Cobertura: sustitucion con padres explicitos diferentes; Object implicito a padre explicito en un namespace; identidad nueva y padre correcto; referencias e instancias antiguas intactas; metodos, constantes y `dispose` antiguos ausentes en la clase nueva; reapertura con el mismo padre conservando identidad y metodos; callback `inherited` una vez por clase nueva; constantes no clase y padres numeric/module/nil conservando TypeError. `Object#id` debe coincidir con `object_id` y emitir cero warnings con `$VERBOSE=true`; la captura de `$stderr` incluye un warning de control antes de la medicion y se restaura con ensure.

No modifica ni sustituye `Module#const_missing`, `Class#inherited`, `Object#id` ni comportamiento del VM para fabricar el resultado. El parent define un callback propio solo para contar creaciones. Un error o asercion fallida deja la evaluacion fallida; no se rescata superclass mismatch. No demuestra compatibilidad jugable ni comportamiento MRI19/31.

Estado: preparada, no ejecutada por el agente autor. La comprobacion funcional corresponde a la cohorte del core corregido que ejecute el agente principal.
