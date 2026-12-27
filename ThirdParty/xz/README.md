# liblzma en FGplay

Archivos de XZ Utils 5.8.5, sin modificar: solo el descompresor de liblzma que usa
libarchive para los `.7z`.

- Origen: <https://github.com/tukaani-project/xz/releases/download/v5.8.5/xz-5.8.5.tar.xz>
- SHA-256: `753b33d20371fc0765e202763ef7771000b255fcb0b73951cf8c2baa86be47d2`
- Configuración: `Sources/ArchiveReader/config/config.h`
- Licencia: `COPYING.0BSD` y `Licenses/XZ-Utils-0BSD.txt`

Para actualizar, sustituye los mismos archivos por los de la versión nueva y pasa
`GameArchiveExtractorTests`.
