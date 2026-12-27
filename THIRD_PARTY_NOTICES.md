# Avisos de terceros

FGplay empaqueta componentes de terceros. Este archivo no sustituye los textos completos de sus licencias.

## mkxp-z

`mkxp-z` es copyright de sus contribuidores, incluidos Amaryllis Kulla (Ancurio), Struma, Splendide Imaginarius y otros contribuidores del proyecto.

El proyecto upstream se encuentra en <https://github.com/mkxp-z/mkxp-z>.

Esta distribución usa versiones modificadas cuyo código fuente correspondiente
se encuentra en los submódulos `ThirdParty/mkxp-z` (macOS) y
`ThirdParty/mkxp-z-apple-mobile` (iOS). Los commits exactos quedan fijados por
los gitlinks del repositorio principal. El archivo
`Patches/mkxp-z-apple-mobile-ios.patch` documenta una parte de los cambios de
compatibilidad iOS, pero no se presenta como inventario exhaustivo: la fuente
exacta es el árbol completo del submódulo fijado y sus propios submódulos.

`mkxp-z` se licencia bajo GNU GPL v2 o posterior. Las compilaciones con HTTPS habilitado, como las empaquetadas por este proyecto, se distribuyen bajo GNU GPL versión 3. El texto completo usado por el proyecto está en:

`ThirdParty/mkxp-z/assets/LICENSE.mkxp-z-with-https.txt`

El mismo texto se copia dentro de los bundles distribuidos como:

`RPG Maker Runner.app/Contents/Resources/Licenses/mkxp-z-GPL-3.0.txt`

`RPG Maker Runner.app/Assets.bundle/Licenses/mkxp-z-GPL-3.0.txt`

## FluidSynth

La reproducción MIDI usa FluidSynth 2.5.2, fijado al commit
`2d07b6ba240d5c40c51d42b8a9ccb0373ca9e1e9`. En iOS se compila como
biblioteca estática con el backend de sistema operativo C++11 y sin descargar
código durante la ejecución. FluidSynth se distribuye bajo GNU LGPL 2.1 o
posterior. El texto completo se incluye en
`Assets.bundle/Licenses/FluidSynth-LGPL-2.1.txt` en iOS y en
`Contents/Resources/Licenses/FluidSynth-LGPL-2.1.txt` en macOS.

Fuente: <https://github.com/FluidSynth/fluidsynth>

## GeneralUser GS

Los juegos que no incluyen SoundFont propio usan GeneralUser GS 2.0.3,
fijado al commit `684543d5e5efaef08d02be50dcda8d552478fa60` y al SHA-256
`9575028c7a1f589f5770fccc8cff2734566af40cd26ed836944e9a5152688cfe`.
El texto publicado por el autor permite usar GeneralUser GS en proyectos de
software y modificar el banco o su empaquetado. El mismo texto advierte que el
autor no puede garantizar al 100 % la procedencia de todas las muestras. No se
añaden aquí condiciones que no aparecen en ese texto. Por ese riesgo de
procedencia, una distribución comercial requiere una decisión jurídica
documentada o la sustitución del banco. El texto completo se incluye en
`Assets.bundle/Licenses/GeneralUser-GS-LICENSE.txt` en iOS y en
`Contents/Resources/Licenses/GeneralUser-GS-LICENSE.txt` en macOS.

Fuente: <https://github.com/mrbumpy409/GeneralUser-GS>

## Fuentes incluidas por mkxp-z

`liberation.ttf` contiene datos tipográficos con copyright 2010 Google
Corporation y copyright 2012 Red Hat, Inc. Su metadata declara SIL Open Font
License 1.1. El bundle incluye el texto completo y esos avisos en
`Assets.bundle/Licenses/Liberation-OFL-1.1.txt` en iOS y en
`Contents/Resources/Licenses/Liberation-OFL-1.1.txt` en macOS.

`wqymicrohei.ttf` declara copyright 2008-2009 WenQuanYi Board of Trustees y
Qianqian Fang, además de copyright de los datos digitalizados de 2007 Google
Corporation y el aviso marcario de Droid. Su licencia es Apache 2.0. El bundle
incluye el texto completo y todos esos avisos en
`Assets.bundle/Licenses/WenQuanYi-Apache-2.0.txt`.

## SDL_GameControllerDB

`assets/gamecontrollerdb.txt` procede de SDL_GameControllerDB. La copia móvil
fijada por el submódulo `ThirdParty/mkxp-z-apple-mobile` en
`1dd50900d19117ee188787fd45b37d9de70ffbc0` tiene SHA-256
`15e39f28880458fd5e8555d8e3c1c1d0a8cb3d67d441df31ebf11ed05d171c89` y es
byte a byte idéntica a la revisión upstream
`5f75163b6ade2f5da9a400699dbdf44ba6a44f7e` (copyright 1997-2022 Sam
Lantinga). La copia macOS fijada por `ThirdParty/mkxp-z` en
`02b67440079abcde012264caaa4e735684649951` tiene SHA-256
`dd4dd9dcb458aa4fbfd9b37ccdd4884b1e2e258edf8a16c3c4df3e77ac5174a0` y es
idéntica a upstream `8d9fefd7b810f2541f78cc7a8ccbd185bc84c7a5` (copyright 1997-2025 Sam
Lantinga). Ambas revisiones usan licencia zlib. El texto y la procedencia fijada
se incluyen en `Assets.bundle/Licenses/SDL-GameControllerDB-zlib.txt` en iOS y en
`Contents/Resources/Licenses/SDL-GameControllerDB-zlib.txt` en macOS.

Fuente: <https://github.com/gabomdq/SDL_GameControllerDB>

## libarchive y liblzma

Los juegos en `.rar` y `.7z` se descomprimen con libarchive 3.8.12 y con el
descompresor de liblzma, de XZ Utils 5.8.5. `ThirdParty/libarchive` y
`ThirdParty/xz` contienen, sin modificar, solo los archivos que hacen falta; el
origen y el SHA-256 de cada descarga están en su `README.md`.

libarchive es copyright de Tim Kientzle, Michihiro NAKAJIMA y sus demás autores, y
se distribuye bajo la licencia BSD de 2 cláusulas. Algunas partes tienen otros
términos: BSD de 3 cláusulas (Universidad de California), Unicode License V3
(tablas de composición de nombres), CC0 1.0 (BLAKE2) y dominio público (PPMd).
liblzma es copyright de los autores de XZ Utils y usa la licencia 0BSD.

Los textos completos se incluyen en `Assets.bundle/Licenses/libarchive-BSD.txt` y
`Assets.bundle/Licenses/XZ-Utils-0BSD.txt` en iOS, y con los mismos nombres en
`Contents/Resources/Licenses/` en macOS.

FGplay no usa código de UnRAR ni de RARLAB.

Fuentes: <https://www.libarchive.org/> y <https://tukaani.org/xz/>

## Bibliotecas del motor

El motor lleva dentro Ruby 1.8, 1.9 y 3.1, SDL 2, SDL_image, SDL_ttf, SDL_sound,
OpenAL Soft, ANGLE, FreeType, libpng, pixman, libogg, libvorbis, libtheora,
theoraplay, PhysicsFS, uchardet, libnsgif, cpp-httplib, LUrlParser y rapidcsv. Los
avisos de copyright y las licencias de todas están en
`Assets.bundle/Licenses/Engine-Libraries.txt` en iOS y en
`Contents/Resources/Licenses/Engine-Libraries.txt` en macOS. En la app se leen en
Ajustes, «Licencia y créditos», «Bibliotecas del motor».

## Código propio de FGplay

Copyright (C) 2026 Álvaro D. y los autores de FGplay. Licencia
`GPL-3.0-or-later`; el texto está en `LICENSE` y, dentro de la app, en
`Licenses/FGplay-GPL-3.0.txt`. Las piezas propias escritas dentro del fork de
mkxp-z siguen su licencia, `GPL-2.0-or-later`. El detalle por carpetas está en
`LICENSING.md`.

## Recursos de marca e icono

El nombre «FGplay», el logotipo y los iconos de la app son la marca del
proyecto y no se licencian bajo la GPL (ver `LICENSING.md`). Los tres logotipos
se dibujan píxel a píxel con `Scripts/brand/logos.py`, sin generadores de
imágenes. El valle, sus personajes y sus animaciones se dibujan igual, con los
scripts de `Scripts/brand/valley/`.

## Música y sonidos

La música, los ambientes y los efectos de la app se han creado con ElevenLabs y
forman parte de FGplay. No se licencian bajo la GPL ni se ofrecen por separado:
quien compile la app por su cuenta puede quitarlos o poner los suyos en
`Sources/FGDesignShared/Sounds/`; sin ellos, la app funciona en silencio.
