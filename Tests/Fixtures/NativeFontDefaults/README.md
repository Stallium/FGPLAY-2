Prueba enfocada de colores default de Font entre sesiones, con cuerpos extraídos de ambas engines y wrapper/GC MRI real Homebrew. Ejecutar desde raíz:

```
python3 Scripts/ios-engine/test-font-defaults.py --workdir output/bloque2-resume-2026-10-03/font-defaults/NEW-DIRECTORY
```

Cada proceso termina en 15 segundos. Plain y ASan/UBSan. Las dos ramas RAPI se compilan sobre MRI 3.4 real: la rama Data_Wrap_Struct comprueba el camino de propiedad, sin demostrar ABI Ruby 1.8. Los stubs Color/TTF/SharedFontState/lookup no renderizan ni abren fuentes. Las excepciones se inyectan en las llamadas de asignación/ivar con MRI real; la variante frozen usa FrozenError real. El allocator público Color falla si se invoca y debe permanecer sin llamadas.

El control anterior extrae initDefaults anterior, mantiene vivos los objetos prestados y falla al comprobar el pointer temporal antes de constructor; evita una UAF deliberada. El caso positivo sí libera los colores previos antes de reset. La prueba arranca MRI con ruby_exec_node y exige que GC.count aumente. Al retirar las raíces de clase removibles, GC real exige cero colores huérfanos. En frozen-second conserva explícitamente Font como constante: un color sigue legítimamente enraizado; después de ruby_cleanup permite como máximo ese único color, sin afirmar una garantía general de finalización para otras versiones MRI. Cada free nativo se contabiliza sin assert y rechaza doble liberación; no usa GC ni free manual simulados. LeakSanitizer se desactiva por el MRI Homebrew sin instrumentar, manteniendo ASan/UBSan y el registro de ownership propio.

Los recibos conservan SHA de fuentes inicial/final, cuerpos extraídos, comandos, binarios y fallos. No se ejecuta ningún motor, app, juego, simulador ni dispositivo.
