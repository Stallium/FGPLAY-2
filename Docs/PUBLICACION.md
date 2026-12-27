# Cómo se publica FGplay en GitHub

Repositorio: <https://github.com/Stallium/FGPLAY-2>.

## Qué se sube y qué no

- **Se sube una instantánea de cada versión**, no el historial de trabajo.
- **Los dos motores (submódulos)** se publican igual, como ramas del mismo
  repositorio:
  - `engine/mkxp-z-apple-mobile`: el motor de iPhone/iPad;
  - `engine/mkxp-z`: el motor de Mac.

  `.gitmodules` apunta a `../FGPLAY-2.git`, así que
  `git clone --recurse-submodules` descarga todo de un solo sitio. Con eso el
  repositorio contiene el código fuente completo que exige la GPL.
- **La música y los sonidos de la app no se suben.** Se pueden oír en la app,
  pero no ofrecer como archivos sueltos (`LICENSING.md`). El proyecto se publica
  sin ellos y compila igual: la app funciona en silencio.
- **Antes de subir**, el script comprueba que no aparecen rutas a la carpeta
  personal de quien publica (`$HOME`) ni archivos de una lista de exclusión, si
  se le da una en `$FGPLAY_PUBLISH_DENYLIST` (expresiones regulares, una por
  línea).

## Cómo publicar una actualización

Prueba en seco, que no sube nada:

```bash
Scripts/dev/publish-snapshot.sh --dry-run fgplay2/main "Mensaje de la versión"
```

Publicación real:

```bash
Scripts/dev/publish-snapshot.sh fgplay2/main "Mensaje de la versión"
```

El script crea una instantánea por motor y otra del proyecto, cada una encima de
la anterior publicada; la primera vez, en un repositorio vacío, cada rama empieza
con su propia instantánea. Si nada cambió, reutiliza la anterior. Después sube
primero los motores y luego `main`. Las referencias `refs/publish/*` recuerdan lo
último que se publicó.
