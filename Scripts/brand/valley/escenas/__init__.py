"""The other places of FGplay: one module each, drawn like the valley.

Every module has `drawings()`, which yields the name and the art of each of
its pieces. export.py writes them in the catalogue with the rest.
"""
from . import azotea, cabana, calabazas, canal, campamento, cielo, fondo, habitacion, jardin, mazmorra, nave, playa, recreativos, reloj, taller, horizontes, vistas

PLACES = (habitacion, recreativos, cielo, playa, cabana, campamento, azotea, nave, fondo, jardin, mazmorra, taller, reloj, canal, calabazas, vistas, horizontes)


def drawings():
    for place in PLACES: yield from place.drawings()
