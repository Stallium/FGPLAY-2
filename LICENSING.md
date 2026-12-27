# Licencia de FGplay

FGplay
Copyright (C) 2026 Álvaro D. y los autores de FGplay (ver `AUTHORS`).

FGplay es software libre: puedes redistribuirlo y modificarlo bajo los términos
de la Licencia Pública General de GNU publicada por la Free Software
Foundation, versión 3 o, a tu elección, cualquier versión posterior
(`GPL-3.0-or-later`). El texto completo está en `LICENSE`.

FGplay se distribuye con la esperanza de que sea útil, pero **sin ninguna
garantía**, ni siquiera la garantía implícita de comerciabilidad o idoneidad
para un propósito particular. Consulta la licencia para más detalles.

## Qué licencia tiene cada parte

| Parte | Licencia | Titular |
|---|---|---|
| Código y documentación propios: `Sources/`, `Tests/`, `Scripts/`, `Docs/`, `project.yml`, recursos de `IOSResources/`, `MacResources/` y `Resources/` salvo la marca (última fila) | `GPL-3.0-or-later` | Álvaro D. y los autores de FGplay |
| Motor móvil `ThirdParty/mkxp-z-apple-mobile`, fork de mkxp-z, incluidas las piezas que hemos escrito en él (por ejemplo `src/perspective/` y los scripts de compatibilidad) | `GPL-2.0-or-later`, como el proyecto original, para poder devolver cambios a mkxp-z | Contribuidores de mkxp-z; nuestras piezas, Álvaro D. y los autores de FGplay |
| Motor de escritorio `ThirdParty/mkxp-z` | `GPL-2.0-or-later` | Contribuidores de mkxp-z |
| Otras dependencias (Ruby, SDL, FluidSynth, libarchive, liblzma, fuentes, SoundFont, etc.) | La suya; ver `THIRD_PARTY_NOTICES.md` y `Licenses/` | Sus autores |
| Música y sonidos de la app (`Sources/FGDesignShared/Sounds/`), creados con ElevenLabs | **No se licencian bajo la GPL** ni se ofrecen por separado; la app funciona sin ellos | Álvaro D. |
| **Marca FGplay**: el nombre «FGplay», el logotipo y los iconos de la app (`Scripts/brand/`, `*/AppIcon*.appiconset`, `LaunchMark.imageset`, `FGDockIcon*.imageset`, `FGLogo*.imageset`, `Resources/Brand/`) | **No se licencian bajo la GPL.** Todos los derechos reservados | Álvaro D. |

## La app distribuida

La app que se distribuye (iPhone, iPad y Mac) es una obra combinada y se ofrece
bajo la GPL versión 3. Su código fuente correspondiente es este repositorio
completo: el contenido de `ThirdParty/`, con sus submódulos fijados, y los scripts de `Scripts/`
necesarios para reconstruir el binario.

### Permiso adicional para tiendas de aplicaciones

Como permiso adicional según la sección 7 de la GPL versión 3, los titulares del
código propio de FGplay autorizan a distribuirlo, en forma de app compilada, a
través de tiendas de aplicaciones como la App Store de Apple, aunque sus
condiciones de uso añadan límites que la GPL no permite, siempre que el código
fuente correspondiente siga disponible para todo el mundo bajo la GPL. Este
permiso solo alcanza al código propio: no cambia la licencia de mkxp-z ni la de
las demás dependencias. Quien modifique FGplay puede quitarlo de su versión.

*Additional permission under GNU GPL version 3 section 7: the copyright holders
of FGplay's own code allow conveying it in object code form through application
stores such as Apple's App Store, even if their terms add restrictions that the
GPL does not allow, provided that the corresponding source stays available to
everyone under the GPL. This permission covers FGplay's own code only.*

### Versiones modificadas

Quien publique una versión modificada puede usar el código libremente según la
GPL, pero debe usar otro nombre y otros iconos.

## Lo que no incluye

El único juego que trae FGplay es «Lumbra», hecho para la app y con su misma
licencia (`Sources/FGDesignShared/Sample/`). No incluye otros juegos, RTP de
terceros ni recursos de Pokémon, y no concede derechos sobre ellos.

FGplay es un proyecto independiente. No está afiliado, patrocinado ni aprobado
por los titulares de RPG Maker (Gotcha Gotcha Games / KADOKAWA), GameMaker
(YoYo Games) ni Pokémon (Nintendo, The Pokémon Company, Game Freak, Creatures).
Esos nombres se usan solo para describir compatibilidad.

