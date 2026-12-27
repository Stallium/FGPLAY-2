# Cómo se publica FGplay 2 para Mac

La app de Mac se distribuye como **descarga directa**: un DMG firmado con
Developer ID, notarizado por Apple y con el ticket grapado, que se abre en
cualquier Mac con Apple Silicon y macOS 14 o posterior sin avisos de Gatekeeper.
Lo genera `Scripts/dev/release-mac.sh`.

## Una sola vez: certificado y credenciales

Solo puede hacerlo el titular de la cuenta de desarrollador.

1. **Certificado «Developer ID Application».** Xcode › Settings › Accounts ›
   el equipo › *Manage Certificates…* › **+** › *Developer ID Application*.
   Comprobación: `security find-identity -v -p codesigning` muestra una línea
   `Developer ID Application: … (LW2LT28Z7R)`.
2. **Credenciales de notarización** en el llavero, con una contraseña específica
   de app (<https://account.apple.com> › Inicio de sesión y seguridad ›
   Contraseñas específicas de app):

   ```bash
   xcrun notarytool store-credentials fgplay2-notary --apple-id <Apple ID> --team-id LW2LT28Z7R
   ```

   La contraseña la pide el propio comando; no se escribe en ningún archivo.
   Comprobación: `xcrun notarytool history --keychain-profile fgplay2-notary`.

El **perfil de aprovisionamiento Developer ID** no se crea a mano: Xcode lo genera
en la primera exportación si su cuenta está abierta en *Accounts*.

## Publicar una versión

```bash
Scripts/dev/release-mac.sh --build 35
```

- **Versión** (`CFBundleShortVersionString`): la de iOS, `MARKETING_VERSION` en
  `project.yml` (ahora 0.1.0). Se cambia con `--version`.
- **Build** (`CFBundleVersion`): el número de la build de iOS con el mismo código
  (35). Una corrección solo para Mac usa 35.1, 35.2…
- **Resultado**: `~/FGplay2Work/mac-release/0.1.0-35/` con
  `FGplay-2-0.1.0-35-macOS.dmg`, su `.sha256`, la app final, el archivo de Xcode
  (con los dSYM), los registros y `release.txt` con el resumen.

El script se niega a seguir con cambios sin confirmar, sin certificado o sin
credenciales, y nunca sobrescribe un DMG publicado con el mismo número. Apple
suele notarizar en pocos minutos; el primer envío de un certificado nuevo tardó
más de una hora.

**Modo prueba.** Sin certificado Developer ID, o con `--test`, hace los mismos
pasos firmando con Apple Development y sin enviar nada a Apple. Sirve para probar
la compilación, la firma, el DMG y las comprobaciones; Gatekeeper rechaza ese
DMG en otros Mac.

## Qué hace

1. Comprueba que los helpers de `BuildArtifacts/MKXP` corresponden al árbol de
   mkxp-z actual. En una versión firma una copia con Developer ID
   (`MKXP_ARTIFACT_ROOT`); la carpeta compartida no se toca.
2. Archiva la app en Release (arm64) con la versión y la build.
3. Exporta con Xcode (`developer-id`): firma la app, añade el perfil Developer ID
   y usa el entorno de iCloud de producción.
4. Devuelve los helpers tal como los firmó `package_mkxp_helpers.sh` y vuelve a
   sellar solo la app exterior. La exportación de Xcode también vuelve a firmar
   lo que hay en `Resources`, y entonces el SHA-256 de cada helper ya no coincide
   con su `metadata.json` y la app se niega a lanzar los juegos.
5. Comprueba la firma (`codesign --verify --deep --strict`), el SHA de los
   helpers, Developer ID, el sello de tiempo, el hardened runtime, que todo sea
   arm64 y que iCloud lleve su perfil.
6. Notariza la app (ZIP), grapa el ticket, crea el DMG con la app y un enlace a
   Aplicaciones, lo firma, lo notariza y grapa el ticket.
7. Simula una descarga: pone la cuarentena a una copia del DMG, saca la app y
   pasa `spctl` y `syspolicy_check distribution`.

## iCloud y el perfil Developer ID

La app de Mac usa CloudKit y un grupo de llavero para sincronizar partidas. Con
Developer ID esos permisos solo valen si la app lleva dentro un perfil Developer
ID que los autorice:

- **Con perfil**, la sincronización con iCloud funciona igual que en iOS.
- **Con los permisos y sin perfil**, macOS cierra la app en cuanto se abre.
  El script lo comprueba antes de crear el DMG.
- **Sin los permisos**, la app se abre y funciona, pero sin sincronización:
  `CloudKitSaveSyncAvailability` la desactiva.

## Subirlo a GitHub como borrador

Lo hace quien publica, cuando la versión está aprobada. El tag apunta a la
instantánea pública del mismo código (ver [PUBLICACION.md](PUBLICACION.md)),
que es además el código fuente que exige la GPL:

```bash
gh release create mac-0.1.0-35 --repo Stallium/FGPLAY-2 --draft \
  --target main --title "FGplay 2 0.1.0 (35) para Mac" --notes-file notas.md \
  ~/FGplay2Work/mac-release/0.1.0-35/FGplay-2-0.1.0-35-macOS.dmg \
  ~/FGplay2Work/mac-release/0.1.0-35/FGplay-2-0.1.0-35-macOS.dmg.sha256
```

El borrador no es público ni crea el tag hasta que se publica desde GitHub.

## La versión de la App Store

Sale del mismo código y del mismo target. Un solo ajuste de compilación elige la
variante: `FGPLAY_MAC_CHANNEL`, que vale `direct` (la descarga, por defecto) o
`store`. Con `store` cambian cuatro cosas:

| | Descarga | App Store |
|---|---|---|
| Identificador | `com.alvarito.fgplay2.AppleLauncher` | `com.alvarito.fgplay2.ios`, el de iPhone y iPad: una sola ficha |
| Permisos | `MacResources/RPGMakerRunner.entitlements` | `MacResources/AppStore.entitlements`, con App Sandbox |
| Motores | sin sandbox | `MacResources/AppStoreHelper.entitlements`: heredan el de la app, y nada más |
| Sello de los motores | el SHA-256 del archivo | además, el de su código (`executableCodeSHA256`) |

```bash
Scripts/dev/release-mac-store.sh --build 44
```

Deja `~/FGplay2Work/mac-store/0.1.0-44/FGplay-2-0.1.0-44-AppStore.pkg` firmado y
comprobado. **No sube nada**: el paquete se sube después con Transporter. Cada
subida de una misma versión necesita un número de build mayor. Con
`--check ARCHIVO.pkg` solo comprueba un paquete ya hecho.

Hace falta el certificado «Mac Installer Distribution» en el llavero. El perfil
de la tienda lo crea Xcode al exportar.

### Por qué hay dos sellos

Antes de abrir un juego, la app comprueba que el motor es el suyo. En la
descarga compara el archivo entero. En la tienda no puede: Xcode firma los
motores otra vez al exportar y Apple vuelve a hacerlo al repartir la app. Lo que
no cambia es su código, así que allí se compara el archivo sin la firma.

### Los permisos, uno a uno

- `files.user-selected.read-write`: leer el juego que elige la persona, y
  escribir las copias de partidas donde diga.
- `files.bookmarks.app-scope`: volver a abrir la carpeta de un juego vinculado
  la próxima vez. La app la mantiene abierta mientras funciona, y así el motor
  también la ve.
- `assets.pictures.read-write`: las capturas van a Imágenes › FGplay 2.
- `device.usb`: los mandos USB que macOS no conoce por su cuenta. Los de Xbox,
  PlayStation, Switch y MFi no lo necesitan; los genéricos los abre el motor
  de RPG Maker directamente, y sin este permiso macOS se lo niega.
- `network.client`: iCloud y los juegos a los que la persona deja conectarse.

### Lo que hay que saber

- Los datos viven en `~/Library/Containers/com.alvarito.fgplay2.ios/`. La
  biblioteca de la descarga no se ve desde ahí: *Ajustes › Traer mi biblioteca*
  la **copia** cuando la persona confirma la carpeta. No hay que usar la
  migración automática de macOS (`container-migration.plist`): mueve los
  archivos y dejaría vacía la otra app.
- Un motor con permisos de más no arranca: macOS lo cierra al abrirlo.
- `ps` no funciona dentro del sandbox. Los procesos del juego se miran con
  `ProcessInspector`.
