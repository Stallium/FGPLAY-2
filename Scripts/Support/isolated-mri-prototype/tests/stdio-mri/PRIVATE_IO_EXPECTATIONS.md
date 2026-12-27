# Cohorte privada IO v29

`private-io-run.py` exige SHA del recibo/dylibs/broker autorizados, ABI1 de
ENV/STDIO/worker-mask/domain y 12 recibos de enlace. No admite cualquier build
por compartir directorio. Destino nuevo y `--execute-confirmed` obligatorios.

Reutiliza `stdio-mri/host.c`, el helper MRI existente y las barreras reales de
`signal-domain-mri/domain-control.h`/`host-mask.h`, sin suites grandes de
señales/worker. Se compila una transformación conservada del host. El broker
revisión 2 mantiene vtable ABI1. Sólo owner mask/altstack se restaura tras leave;
no hay restore global de ENV/STDIO/disposiciones ni MAIN/peer masks.

Fixture original ASCII compatible18 más `private-io-extra.rb`: fresh state,
syscall getpid/write rechazados (18/19 errno45,31 NotImplementedError), select
STDIN privado y FD128 con pipe listo, y File ordinario retenido hasta cleanup.
Se registra RLIMIT_NOFILE y F_DUPFD desde C, sin cambiar soft/hard limits. 128
es FD alto relativo a STDIN, pero queda dentro de capacity fija MRI18 y del
límite256 medido en sim; no prueba select >1023.

La secuencia ejecuta18→19→31 y se detiene al primer fallo. Cada proceso carga,
limpia y descarga dos VM A/B. Gates incluyen máscaras propias MAIN/peer,
slots kernel/broker, host FILE/FD/content/offset/flags, threads/FD/TLS, leases,
joins, dispose y unload. Los recibos preservan hash, stdout/stderr, fixture,
transform y causas. Ningún juego/app/device/user library participa.

El intento previo con mínimo256 falló EINVAL porque el límite256 excluye ese
FD. Se preservó el diagnóstico; la fixture corregida registra mínimo128.
No modificar expectativa runtime para convertir un fallo en aceptación.
