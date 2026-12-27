"""The clothes of every place: one module each, like escenas/.

A module has `Outfit`, and its name is the one the place gives in Swift:
`outfit: .outfitBeach` for the sheet called Beach.
"""
from . import azotea, cabana, calabazas, campamento, comun, fondo, habitacion, jardin, mazmorra, nave, navidad, nochevieja, playa, recreativos, sanvalentin

PLACES = (habitacion, recreativos, playa, cabana, campamento, azotea, nave, fondo, jardin, mazmorra, navidad, nochevieja, sanvalentin, calabazas)
CLASSIC = comun.Outfit()
OUTFITS = (CLASSIC, *(place.Outfit() for place in PLACES))
