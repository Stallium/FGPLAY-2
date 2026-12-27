# Terminación de sesión sin UIKit

El runner extrae cuerpos reales de `app_bridge.cpp`: request, close callback y
readiness; copia declaraciones reales del estado que usan. El reset adapter
contiene el prefijo real mutex/epoch/readiness del reset y su store real de
terminate=false, dentro de esa misma adquisición. Omite los resets de render,
audio, attestation y otros subsistemas. El prefijo real del event loop hasta
waitRc se compila en un adapter mínimo; no se replica su política.

Cola dispatch fija, SDL y observers son dependencias controladas. No hay UIKit,
motor/app/juego/sim. Barreras y try_lock deterministas; sin sleeps. El control
reconstruido elimina sólo checks de epoch del callback extraído, conservando
la fuente intacta y etiquetando ese control como reconstruido.
