# Juegos MV/MZ de prueba para el adaptador HTML

`HTMLRuntimeAdapterTests` carga estas carpetas en un WKWebView con el adaptador real
(`HTMLRuntimeViewModel`). No son los core scripts de RPG Maker: reproducen solo lo que
el adaptador toca, escrito como lo escriben MV 1.6 y MZ:

- `Utils.isNwjs` y `Utils.isOptionValid` (que fallan si la página define un `nw` a medias),
  y `Main.hookNwjsClose` de MZ (`nw.Window.get()`).
- `StorageManager` en modo navegador (`localStorage` en MV, `localforage` en MZ, con la
  clave de prueba y `$dataSystem.advanced.gameId`) y en modo local (`require("fs")`).
- `Input`, `WebAudio._context` y un bucle de `requestAnimationFrame` en `SceneManager`,
  para la pausa, el mando y los atajos.
- `MZ/js/libs/localforage.min.js` imita localforage 1.x: cuando su driver está listo copia
  sus métodos sobre la instancia, como hace la librería real.
