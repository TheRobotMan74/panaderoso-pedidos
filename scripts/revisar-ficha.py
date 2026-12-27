#!/usr/bin/env python3
"""Revisa los textos y las fotos de la ficha de la App Store (tienda/iphone) antes de mandarlos."""
import json
import re
import struct
import sys
from pathlib import Path

FICHA = Path(__file__).resolve().parent.parent / 'tienda' / 'iphone'
# Lo más que acepta Apple en cada campo.
LIMITES = {
    'name': 30, 'subtitle': 30, 'keywords': 100, 'promotional_text': 170, 'description': 4000,
    'release_notes': 4000, 'support_url': 255, 'marketing_url': 255, 'privacy_url': 255,
}
MEDIDAS = {(1320, 2868), (1290, 2796), (1260, 2736)}  # iPhone de 6.9 pulgadas, parado


def medida(foto):
    """Ancho y alto de un JPG, leyendo su encabezado."""
    datos, i = foto.read_bytes(), 2
    while i < len(datos):
        marca, largo = struct.unpack('>HH', datos[i:i + 4])
        if 0xFFC0 <= marca <= 0xFFC3:
            alto, ancho = struct.unpack('>HH', datos[i + 5:i + 9])
            return ancho, alto
        i += 2 + largo
    return None


fallas = []
textos = FICHA / 'textos'
for campo, tope in LIMITES.items():
    ruta = textos / 'es-MX' / f'{campo}.txt'
    texto = ruta.read_text(encoding='utf-8').strip() if ruta.exists() else ''
    if not 0 < len(texto) <= tope:
        fallas.append(f'{campo}: lleva {len(texto)} letras (de 1 a {tope})')
    # Apple no deja nombrar otras tiendas, y rechaza los emojis en la ficha.
    if re.search(r'android|google play|play store', texto, re.I):
        fallas.append(f'{campo}: habla de Android')
    if re.search('[\U0001F000-\U0001FFFF\u2600-\u27BF]', texto):
        fallas.append(f'{campo}: lleva emojis')
notas = (textos / 'review_information' / 'notes.txt').read_text(encoding='utf-8').strip()
if len(notas) > 4000:
    fallas.append(f'notas para Apple: {len(notas)} letras (tope 4000)')
json.loads((FICHA / 'edad.json').read_text(encoding='utf-8'))

fotos = sorted((FICHA / 'fotos' / 'es-MX').iterdir())
if not 3 <= len(fotos) <= 10:
    fallas.append(f'hay {len(fotos)} fotos (de 3 a 10)')
for foto in fotos:
    if foto.suffix != '.jpg' or medida(foto) not in MEDIDAS:
        fallas.append(f'{foto.name}: tiene que ser .jpg de 1320 x 2868')

for f in fallas:
    print(f'::error::{f}')
print('La ficha tiene algo que corregir.' if fallas else f'La ficha está bien: {len(LIMITES)} textos y {len(fotos)} fotos.')
sys.exit(1 if fallas else 0)
