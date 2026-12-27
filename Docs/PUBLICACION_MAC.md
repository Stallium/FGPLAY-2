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
