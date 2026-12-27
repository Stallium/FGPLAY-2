# Matriz futura Time/TZ/locale privada: preparada, no ejecutada

No builder/API TIME aceptado todavía. No se han ejecutado Ruby, VM,
simuladores, apps, juegos, dispositivos ni otra cohorte nativa. `prepare.py`
usa calendario UTC de Python y offsets POSIX explícitos, sin leer la zona del
host ni usar `localtime`/`mktime` como oracle.

## Casos sintéticos

12 filas: cada TZ por epoch0, 2024-01-15 12:00 UTC y 2024-07-15 12:00 UTC.
Las tres fechas están lejos de transiciones ambiguas/no existentes.

| ENV TZ | Offsets segundos | Local epoch0 | Zona | DST verano2024 |
|---|---|---|---|---|
| UTC0 | 0/0/0 | 1970-01-01 00:00, jueves4 | UTC | false |
| GMT-3 | +10800/+10800/+10800 | 1970-01-01 03:00, jueves4 | GMT | false |
| EST5EDT,M3.2.0/2,M11.1.0/2 | -18000/-18000/-14400 | 1969-12-31 19:00, miércoles3 | EST/EST/EDT | true |
| TZ eliminado; default privado GMT-2 | +7200/+7200/+7200 | 1970-01-01 02:00, jueves4 | GMT | false |

`GMT-3` usa signo POSIX: +3 horas al este. Al eliminar TZ, el test exige que
el futuro **inicializador privado** haya fijado default GMT-2: la fixture no
lo sustituye escribiendo TZ ni acepta silenciosamente la zona del host.
Epochs 2024: invierno1705320000, verano1721044800. Los lunes de ambas fechas
UTC/local tienen weekday1; el cambio de fecha del epoch0 EST discrimina
weekday de conversión y `%w`, relevante para el defecto del probe IANA
anterior. No se infiere que el componente nuevo tenga ese defecto.

Cada fila comprueba `Time.at(...).localtime` y `.utc`: campos, wday, `%w`,
offset, zone, dst y epoch; `Time.local`/`Time.utc` roundtrip y construcción de
campos locales como UTC (epoch+offset). Se usa un Time nuevo tras cada cambio
TZ: no se presupone invalidación de caches de objetos Time ya convertidos.
Las fechas evitan el filtro Apple LP64 de >INT_MAX en time.c19/31, por lo que
no atribuyen soporte2038+ ni validan folds/gaps DST.

## Diferencias de fuente legacy y política explícita

Fuentes de referencia fijadas en `/tmp/rpgmr-isolated-mri-v29-private-io-sim-20261003`;
el recibo de preparación conserva SHA de los archivos consultados.

| Campo/API | MRI18 | MRI19 | MRI31 |
|---|---|---|---|
| Time#zone UTC | time.c1674 fuerza `UTC` | zone UTC del objeto | zone UTC del objeto |
| Time#strftime | time.c1784/1797/1802 y1869/1897 pasa struct tm a libc, sin epoch/flagUTC | rb_strftime con timev/ts/gmt | rb_strftime con timev/ts/gmt |
| `%s` | Política elegida por root: mktime de zona privada. Locales inequívocos deben dar epoch original; UTC se OBSERVA aparte, sin usar oracle19/31 | strftime.c394–409: segundos originales timev/ts | strftime.c487–502: segundos originales timev/ts |
| `%z` UTC | No proyectar formatter19/31 a libc18; observación separada con esperado descriptivo | strftime.c471: gmt fuerza0 | strftime.c544: gmt fuerza0 |
| `%Z` UTC | Time#zone fuerzaUTC, pero strftime recibe tm_zone de libc; no son el mismo camino. Observación hasta contrato | strftime.c511: `UTC` | strftime.c624: `UTC` |
| Encoding.locale_charmap | Sin API Encoding | encoding.c1453 lee nl_langinfo(CODESET) | localeinit.c56 lee nl_langinfo(CODESET) |
| NKF default locale | Defaults compilados legacy; no copiar contrato31 | Defaults propios de versión/build | nkf-utf8/nkf.c777–829: DEFAULT_CODE_LOCALE llama nl_langinfo; fallbackUTF8 |

El test exige igualdad `%s/%z/%Z` con epoch/offset/zone en19/31. En18 sólo
`%s` local se convierte en assert bajo la política elegida. `%s` UTC y `%z/%Z`
legacy18 se registran como `TIME_OBSERVATION`; **no hay PASS de adaptación
completa** por producir esos registros. Tampoco se fija un supuesto valor
UTC18 como epoch-offset: mktime puede interpretar `tm_isdst`, por lo que hay
que medir bajo el contrato elegido, no inventarlo desde los otros dialectos.

Locale necesita `expected_charmap` explícito del futuro host si la API existe.
Sin ese valor se registra pendiente; en18 la ausencia se documenta y no se
presenta como check de encoding aprobado. NKF usa bytes UTF8 hiragana A:
`-wW` es sanity explícito; `-W` (default) y guess se observan por versión. Si
el host fija `require_nkf=true`, LoadError falla; si no, la ausencia es un gap
de cobertura explícito. No se equipara ASCII o bytesUTF8 válidos con locale
aislado completo, ni se presupone que cambiar ENV LANG modifique locale.

## Integración futura exacta

Load/eval protegido: `matrix-data.rb` generado → `fixture.rb`; después:

```ruby
RPGMRPrivateTimeFixture.run({
  'default_tz' => 'GMT-2',
  'result_path' => '/TEMP_PRIVATE/results.tsv',
  'expected_charmap' => 'UTF-8',
  'require_nkf' => true
})
```

Ese ejemplo expresa **opciones del fixture**, no una API/builder TIME ya
disponible. Los valores charmap/presencia NKF los debe fijar el host aceptado.
Antes de Ruby: inicializar ENV, STDIO, TIME/locale y broker según contratos
que root cierre; después repetir A/B, host TZ/locale/ENV distintos y observar
preservación host con gates existentes. No se han añadido runner ni comandos
simulator para intentar suplir una API aún inexistente.

`TIME_ASSERTIONS_PASS` sólo informa asserts configurados. Observaciones no se
convierten en aceptación. Los fallos se acumulan con actual/expected antes de
raise protegido; logs sintéticos TSV sin dependencias JSON Ruby18. La fixture
restaura únicamente su ENV privado anterior al terminar, nunca ENV host.
