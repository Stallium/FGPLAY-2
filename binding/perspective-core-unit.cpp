/*
** perspective-core-unit.cpp
**
** Compiles the Ruby-independent pixel core of the perspective renderer
** (src/perspective) into each Ruby binding object, next to its binding
** (perspective-binding.cpp).
**
** Both binding pipelines - the merged objects of the native dependency
** build and Scripts/Support/isolated-mri-prototype/build-bindings.py -
** compile every .cpp file of binding/ once per Ruby version, so including the
** core sources here keeps the core and its binding in step without a second
** source list to maintain. The standalone tests (tests/perspective-core)
** compile the same .cpp files directly, without Ruby or SDL.
*/

#include "../src/perspective/raster-filters.cpp"
#include "../src/perspective/camera-projection.cpp"
#include "../src/perspective/map-atlases.cpp"
#include "../src/perspective/terrain-relief.cpp"
#include "../src/perspective/frame-renderer.cpp"
#include "../src/perspective/billboard-raster.cpp"
