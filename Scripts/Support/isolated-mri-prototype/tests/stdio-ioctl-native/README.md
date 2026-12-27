# Fixture nativa de ioctl con dos argumentos

Ejecuta únicamente C macOS en procesos hijo. `caller.c` usa headers Darwin ordinarios y se compila en una TU separada del adaptador real. La dylib se carga RTLD_LOCAL; sólo exporta inicialización/teardown y tres entradas de fixture. El host usa libc sin interposición global.

```sh
python3 Scripts/Support/isolated-mri-prototype/tests/stdio-ioctl-native/run.py --output /ruta/nueva
```

El runner exige el SHA asignado del fix puntual de `session-stdio-interpose.c`, congela fuentes, compila adaptador/caller/host con `-std=c11 -O2 -Wall -Wextra -Werror` y repite plain y ASan/UBSan. Verifica por nm que el caller importa ioctl ordinario y la dylib lo resuelve al wrapper local, sin exportarlo.

Contratos probados:

- `ioctl(1/2,FIOCLEX)` y `ioctl(1/2,FIONCLEX)` con **dos argumentos** cambian FD_CLOEXEC en los FD privados reales; flags/inode/objetos FILE de stdout/stderr host quedan intactos.
- Los mismos comandos funcionan para un socket ordinario propio de la fixture.
- Descriptor lógico cerrado y descriptor ordinario cerrado producen EBADF en ambos comandos.
- `FIONBIO` y `FIONREAD` con **tres argumentos** conservan sus efectos: nonblock consultado desde libc y bytes pendientes comprobados mediante datos conocidos.
- Teardown conserva el host y libera la imagen; nunca se ejecuta MRI, app, juego o dispositivo.

El paso de sanitizers no demuestra por sí solo ausencia de lectura variádica inválida: normalmente no detectan un argumento inexistente. Se combina la fixture de dos argumentos con el hunk temprano fijado que retorna antes de va_start/va_arg. **Otros comandos sin argumento, IOC_VOID o con argumento entero aún requieren contrato específico**; TIOCSIG no se deduce del tamaño codificado. No se afirma aislamiento STDIO completo ni se atribuye este fix a los cores v27 anteriores.
