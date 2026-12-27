# Certificados de turbo

Esta carpeta se copia como una referencia de carpeta dentro de los recursos
firmados de las aplicaciones iOS y macOS.

No contiene certificados aprobatorios de fábrica. Un informe solo debe
añadirse después de completar la matriz física descrita en
`Docs/runtime-enhancements-13-20-29.md` y validarlo con
`Scripts/validate_turbo_certification.rb`.

Nombres admitidos:

- `<perfil>-ios.json`
- `<perfil>-macos.json`

El runtime rechaza archivos ausentes, enlaces simbólicos, esquemas
desconocidos, huellas no coincidentes, factores no certificados y cualquier
informe que no cubra el runtime completo.

En macOS un JSON firmado tampoco basta por sí solo. La huella
`runtimeConfigurationFingerprint` debe proceder exclusivamente de la
representación canónica `rpgmr-native-runtime-config-v1` desafiada al helper y
encapsulada por `rpgmr-turbo-runtime-config-v1`. El lanzamiento certificado se
ejecuta desde un `content-lease` sellado cuya identidad de juego debe coincidir
con el informe. Una dependencia externa no sellada, una respuesta nativa
duplicada/reordenada, una mutación entre startup y preflight o un witness de
lease inválido fuerza ×1.

El helper recalcula ese witness al arrancar; no acepta el valor del entorno
como prueba. La identidad efímera incluye ruta NFC, tipo, `dev`, inode, tamaño,
`ctime`, modo y flags de todas las entradas selladas, incluido el directorio
exterior. Sustituir o renombrar el lease por otra copia con bytes idénticos
revoca la sesión antes de admitir turbo o en la vigilancia periódica.

Los perfiles reconocidos sin certificado candidato continúan ejecutándose
desde su fuente normal. El lease se crea para un candidato firmado coincidente
o para campañas explícitas con `RPGMR_CERTIFICATION_CANDIDATE=1` /
`RPGMR_CERTIFICATION_STRICT=1`.
