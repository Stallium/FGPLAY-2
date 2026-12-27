# Tiempo y locale privados — estado del 3 de octubre de 2026

Los componentes siguientes son candidatos nativos. El builder tiene un perfil
explícito `--time-context private`; el loader de la app todavía no lo adopta. No constituyen aislamiento temporal completo del
producto ni cambian la app instalada.

## Conversión con contexto explícito

`session-time-zone.c/.h` usa `tzalloc`, `localtime_rz` y `mktime_z` de la copia
fijada IANA2026e, con todos sus símbolos prefijados y ocultos. Cada contexto
recibe un default explícito; NULL en una conversión significa ese default, no
el entorno del host. UTC tiene su propio contexto. El cambio de zona es
transaccional: si falla, la operación informa del fallo y el contexto anterior
sigue siendo propiedad del objeto, sin usarse para responder esa solicitud.

Un mutex por contexto protege la selección y conversión. Las abreviaturas
`tm_zone` se internan hasta destruir el contexto: copiar un `tm` y cambiar TZ no
deja un puntero al estado IANA ya liberado. Destruir exige que todos los usuarios
hayan terminado. No se registra un destructor TLS del componente.

La corrección `vendor/tzcode2026e/weekday-overflow.patch` aplica módulo7 a los
términos de años bisiestos antes de estrechar a int. El oracle reproduce nueve
weekdays incorrectos con upstream y corrige los nueve; 27 conversiones y
roundtrips IANA pasan. La diferencia DST1624 respecto a Darwin se conserva como
semántica histórica distinta, sin prometer paridad universal.

Las 16 pruebas del componente (plain y ASan/UBSan) incluyen dos contextos,
cambios del TZ host, cadenas antiguas tras1000 cambios, epoch−1 válido, errores
con recuperación, workers concurrentes y200 ciclos create/destroy con FD
exactos. Después sólo se prefijaron cinco símbolos adicionales: el `__text` es
idéntico con los mismos flags y compilan objetos Mac/iOS/simulador. Los objetos
iOS no se ejecutaron.

## Locale y charmap

`session-locale.c/.h` crea un locale_t de nombre explícito y conserva una copia
del CODESET. `nl_langinfo` se enlaza localmente y consulta ese locale_t mediante
la API `_l`. No llama a setlocale/uselocale. Nombre vacío y NULL se rechazan
porque newlocale interpretaría el vacío con el entorno del proceso. Una imagen
admite una sola inicialización exitosa; después de destruirla no se reutilizan
sus globales para otra sesión.

Dos imágenes C/es_ES.UTF-8 pasan consultas en main/workers y cambios posteriores
de locale/LANG del host, más errores y destrucción tras join. Nueve objetos
compilan para tres plataformas. Aún no acredita Encoding.locale_charmap/NKF en
MRI enlazada ni aislamiento de todas las funciones libc sensibles al locale.

## Fronteras todavía abiertas para adoptar en MRI

1. El host debe suministrar snapshot ENV y default TZ/locale de propiedad
   explícita antes del init. No volver a enumerar/restaurar `environ` global ni
   afirmar captura POSIX exacta con ProcessInfo: convierte bytes UTF-8 inválidos.
2. Conectar ENV['TZ'] a la selección privada y adaptar entradas localtime,
   gmtime, mktime, timegm, tzset y buffers no reentrantes. Dar prioridad al estado
   propio frente a llamadas globales y liberar después de Ruby/threads.
3. Validar el formatter en MRI1.8. El candidato adaptado de Darwin conserva
   nombres/composición/padding y consulta contexto privado para `%s`/`%Z`.
   La cohorte nativa Mac pasa 15.336 comparaciones y108 casos adicionales de
   `%OB`/`%Ob`/`%+`, incluidos buffers y tm_zone NULL; no prueba toda fecha ni iOS.
   MRI18 sólo entrega struct tm: `%s` conserva mktime privado, mientras19/31
   llevan epoch/UTC en sus formatters propios. No igualar ambas semánticas.
4. Delimitar named zones/TZif disponibles en cada plataforma y el default del
   sistema sin fallback silencioso UTC. Los probes actuales usan reglas POSIX;
   no acreditan el contenido del filesystem de un iPhone físico.
5. Fijar política de TZ inválido y fechas extremas frente a los dialectos; el
   componente estricto no impone aún esa política al API Ruby.
6. ABI1 de tiempo/locale, objetos/inputs/provenance/verificador y rechazo en
   bindings ya están implementados, con cohorte pura MRI18/19/31 del perfil.
   Mantener esos gates al integrar bindings y antes del
   cambio de loader, manteniendo gates de señales, STDIO y recursos.

## Evidencia

- [Weekday](../../../output/env-native-tests/timezone-weekday-oracle/RESULTADOS.md)
- [Contexto TZ](../../../output/env-native-tests/time-zone-native/RESULTADOS.md)
- [Prefijos y objetos](../../../output/env-native-tests/time-zone-native/prefixed-platform-objects/receipt.json)
- [Locale](../../../output/env-native-tests/locale-native/RESULTADOS.md)
- [Formatter anterior y diferencias](../../../output/env-native-tests/timezone-format-parity/RESULTADOS.md)
- [Fuente primaria strftime Darwin](https://github.com/apple-oss-distributions/Libc/blob/main/stdtime/FreeBSD/strftime.c)

## Adaptador libc y lifecycle implementados

`session-time-interpose.c` enlaza ocultamente localtime/gmtime y variantes,
mktime/timegm/tzset/strftime y asctime/ctime. `nl_langinfo` usa el locale propio.
La inicialización exige ENV privado ya listo y nombres explícitos; crea zona,
formatter, key TLS y locale de forma transaccional. Antes de init o después del
cierre las llamadas fallan con ENXIO; no usan el proceso como fallback.

Cada hilo conserva su struct tm y buffer ASCII. Su destructor elimina el registro;
el owner libera su registro y borra la key antes de descargar. Destroy exige
el hilo inicializador y rechaza buffers de workers todavía vivos. Ese control
NO demuestra quiescencia de callers reentrantes: el host debe verificar los joins
y dominio de señales después de Ruby cleanup, luego destruir tiempo antes de
ENV/zone. La integración nativa pasa79 checks plain y79 ASan/UBSan; la cohorte MRI
posterior verifica el orden con los tres dialectos, como se detalla abajo.

Asctime conserva nombres ingleses y el límite26 para buffers del llamante, con
un buffer privado mayor para la forma no reentrante y EOVERFLOW sin escritura
si no cabe. El año se obtiene del formatter privado para evitar overflow.
Referencia de comportamiento: Apple Libc pin c5a3293354e22262702a3add5b2dfc9bb0b93b85.

El perfil del builder exige el dominio privado y añade cuatro objetos, sus fuentes
y vendors fijados, ABI1 y verificación de imports/exports. build-bindings rechaza
este perfil hasta incorporar su contrato. La licencia/atribución de Berkeley se
copia con los inputs y debe distribuirse también con la app cuando se incorpore.

- [Formatter privado](../../../output/bloque2-resume-2026-10-02/time-format-native/RESULTADOS.md)
- [Mapa de imports y lifecycle](../../../output/env-native-tests/time-locale-integration-map/MAPA.md)

## Cohorte MRI v31 aceptada (C locale, seis VMs)

A/B por18/19/31:1484asserts TIME y336 STDIO, preservación del TZ host cambiado
después de inicializar el contexto invitado, masks/kernel/recursos y seis unloads.
Tiempo se destruye después de Ruby cleanup/joins y antes de ENV/allocator;
ready y buffers terminan en cero. Se conservaron dos fallos de fixture y se
referencian resultados individuales de18/19 y la repetición exclusiva31 sin
reetiquetar los recibos anteriores. No hubo edición de runtime para pasar.

NKF está ausente de los paquetes18/19 previos y actuales: capacidad pendiente,
no PASS de extensión.31 comprueba salida UTF8 explícita y el ArgumentError
correcto cuando sólo se especifica la entrada. Ese error ocurre antes del
default locale, por lo que no acredita conversión implícita sensible al locale.
Encoding.locale_charmap19/31 sí comprueba US-ASCII del contexto C.

MRI18 conserva mktime privado para strftime%s (semántica struct tm de su
formatter legacy). Los formatos UTC%s/%z/%Z quedan observaciones explícitas;
no se equiparan a19/31 ni se declara modernización completa de Time18.
Named zones físicas y adopción del loader siguen pendientes.

[Recibos, casos y fallos](../../../output/bloque2-resume-2026-10-02/private-time-mri/RESULTADOS.md).
