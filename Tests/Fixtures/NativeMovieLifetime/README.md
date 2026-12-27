# Movie lifetime: harness nativo dirigido

El runner extrae métodos exactos de Movie desde producción y su header real; las dependencias externas son stubs explícitos. No modifica Movie ni ejecuta vídeos.

Ejecutar desde la raíz con una carpeta nueva:

```sh
python3 Scripts/ios-engine/test-movie-lifetime.py --output output/movie-lifetime-unique
```

El pin del source aceptado por root está en el runner; un cambio de producción requiere revisión y actualizar ese pin de forma explícita. No reusar carpetas de evidencia. Doce casos se ejecutan plain y ASan/UBSan en hijos acotados; el worker destructor utiliza un pthread real. La extracción usa el extractor de test-resource-disposal.py y el recibo registra hashes/líneas de cada método y entradas antes/después.

streamMovieAudio sólo se compila; play se extrae exactamente y ejecuta tres iteraciones con stubs y pthread idle real. El fallo de malloc en queue y consumidor instantáneo tras unlock son seams explícitos de la fixture; no se prueba codec/render/audio real. LeakSanitizer desactivado. Los dos fallos de compilación iniciales y el PASS final están documentados en output/bloque2-resume-2026-10-02/movie-lifetime-fix/RESULTADOS.md. La cohorte posterior de transferencia/play está en RESULTADOS_TRANSFER.md, con identidad y recibo distintos.
