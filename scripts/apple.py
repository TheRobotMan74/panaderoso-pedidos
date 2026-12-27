#!/usr/bin/env python3
"""Lo que hace falta en la cuenta de Apple para firmar y subir la app de iPhone.

Lo corre .github/workflows/appstore.yml con la llave de App Store Connect (secretos
APPLE_API_KEY, APPLE_API_KEY_ID y APPLE_API_ISSUER_ID de GitHub).

  python3 scripts/apple.py llave ARCHIVO   guarda la llave en ARCHIVO, bien formada
  python3 scripts/apple.py certificado DIR hace un certificado para firmar y su perfil; deja en DIR
                                           llave.pem, certificado.cer y perfil.mobileprovision
  python3 scripts/apple.py preparar        da de alta el nombre de la app (mx.panaderoso.pedidos)
                                           con sus avisos, si todavía no está; deja en GITHUB_OUTPUT
                                           el equipo y si ya existe la ficha

Se puede correr las veces que sea: lo que ya existe se deja igual.
"""
import base64
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

PAQUETE = 'mx.panaderoso.pedidos'
API = 'https://api.appstoreconnect.apple.com/v1'
# App Attest (el pase que dice que es nuestra app original) no hace falta aquí: en TestFlight y en
# la App Store funciona sin prenderlo.
PERMISOS = ['PUSH_NOTIFICATIONS']
# El perfil que hace este programa. Con él se reconoce qué certificado es suyo y se puede borrar.
PERFIL = 'Panaderoso GitHub'


def falla(texto):
    print(f'::error::{texto}')
    sys.exit(1)


def secreto(nombre):
    valor = os.environ.get(nombre, '').strip()
    if not valor:
        falla(f'Falta el secreto {nombre} en GitHub.')
    return valor


def llave_pem():
    """La llave tal como la da Apple, aunque al copiarla del celular se hayan movido los renglones."""
    texto = secreto('APPLE_API_KEY')
    m = re.search(r'BEGIN PRIVATE KEY-+(.*?)-+\s*END', texto, re.S)
    cuerpo = re.sub(r'\s+', '', m.group(1) if m else texto)
    if not re.fullmatch(r'[A-Za-z0-9+/]+=*', cuerpo) or len(cuerpo) < 150:
        falla('El secreto APPLE_API_KEY no se ve completo: copia todo el archivo .p8, '
              'desde -----BEGIN PRIVATE KEY----- hasta -----END PRIVATE KEY-----.')
    renglones = [cuerpo[i:i + 64] for i in range(0, len(cuerpo), 64)]
    return '\n'.join(['-----BEGIN PRIVATE KEY-----', *renglones, '-----END PRIVATE KEY-----', ''])


def guardar(ruta, texto):
    with os.fdopen(os.open(ruta, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), 'w') as f:
        f.write(texto)


def b64(datos):
    return base64.urlsafe_b64encode(datos).rstrip(b'=').decode()


def firma_plana(der):
    """openssl firma en formato DER; el pase de Apple lleva los dos números pegados (32 + 32 bytes)."""
    pos, numeros = 2, []
    for _ in range(2):
        assert der[pos] == 2
        largo = der[pos + 1]
        numeros.append(int.from_bytes(der[pos + 2:pos + 2 + largo], 'big').to_bytes(32, 'big'))
        pos += 2 + largo
    return b''.join(numeros)


def pase():
    ahora = int(time.time())
    partes = [
        {'alg': 'ES256', 'kid': secreto('APPLE_API_KEY_ID'), 'typ': 'JWT'},
        {'iss': secreto('APPLE_API_ISSUER_ID'), 'iat': ahora, 'exp': ahora + 900, 'aud': 'appstoreconnect-v1'},
    ]
    texto = '.'.join(b64(json.dumps(p, separators=(',', ':')).encode()) for p in partes)
    with tempfile.TemporaryDirectory() as carpeta:
        ruta = os.path.join(carpeta, 'llave.p8')
        guardar(ruta, llave_pem())
        r = subprocess.run(['openssl', 'dgst', '-sha256', '-sign', ruta], input=texto.encode(), capture_output=True)
    if r.returncode != 0:
        falla('La llave del secreto APPLE_API_KEY no sirve: vuelve a copiarla completa.')
    return f'{texto}.{b64(firma_plana(r.stdout))}'


def pide(metodo, ruta, cuerpo=None):
    req = urllib.request.Request(
        API + ruta,
        method=metodo,
        data=json.dumps(cuerpo).encode() if cuerpo else None,
        headers={'Authorization': f'Bearer {pase()}', 'Content-Type': 'application/json'},
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.loads(r.read() or b'{}')
    except urllib.error.HTTPError as e:
        texto = e.read().decode(errors='replace')
        try:
            return e.code, json.loads(texto)
        except ValueError:
            return e.code, {'errors': [{'detail': texto[:300]}]}


def exige(respuesta, que):
    estado, datos = respuesta
    if estado < 300:
        return datos
    motivo = '; '.join(e.get('detail') or e.get('title') or '' for e in datos.get('errors', []))
    if estado == 401:
        motivo += ' (revisa que los 3 secretos de Apple sean de la misma llave)'
    if estado == 403:
        motivo += ' (la llave necesita ser Admin, o falta aceptar un contrato en developer.apple.com/account)'
    falla(f'{que}: {estado} {motivo}')


def busca():
    filtro = urllib.parse.urlencode({'filter[identifier]': PAQUETE, 'limit': 50})
    datos = exige(pide('GET', f'/bundleIds?{filtro}'), 'No se pudo leer la cuenta de Apple')['data']
    # El filtro de Apple también regresa los que solo se parecen.
    return next((d for d in datos if d['attributes']['identifier'] == PAQUETE), None)


def certificado(carpeta):
    """Un certificado nuevo cada vez: así su llave privada nunca se guarda en ningún lado.

    Antes borra el de la vez pasada (lo ya subido a Apple no se afecta). Los demás ni los toca.
    """
    def en(nombre):
        return os.path.join(carpeta, nombre)

    app_id = busca() or falla('Falta dar de alta el nombre de la app: corre antes "preparar".')
    filtro = urllib.parse.urlencode({'filter[name]': PERFIL, 'include': 'certificates', 'limit': 50})
    viejos = exige(pide('GET', f'/profiles?{filtro}'), 'No se pudieron leer los perfiles')['data']
    for perfil in (p for p in viejos if p['attributes']['name'] == PERFIL):
        exige(pide('DELETE', f"/profiles/{perfil['id']}"), 'No se pudo borrar el perfil anterior')
        for c in perfil['relationships']['certificates'].get('data', []):
            estado, _ = pide('DELETE', f"/certificates/{c['id']}")
            print(f'Certificado anterior: {"borrado" if estado < 300 else f"ya no estaba ({estado})"}.')

    os.makedirs(carpeta, mode=0o700, exist_ok=True)
    guardar(en('llave.pem'), subprocess.run(['openssl', 'genrsa', '2048'], check=True, capture_output=True, text=True).stdout)
    solicitud = subprocess.run(['openssl', 'req', '-new', '-key', en('llave.pem'), '-subj', '/CN=Panaderoso/C=MX'],
                               check=True, capture_output=True, text=True).stdout
    nuevo = exige(pide('POST', '/certificates', {'data': {
        'type': 'certificates',
        'attributes': {'certificateType': 'DISTRIBUTION', 'csrContent': solicitud},
    }}), 'No se pudo hacer el certificado')['data']
    respuesta = pide('POST', '/profiles', {'data': {
        'type': 'profiles',
        'attributes': {'name': PERFIL, 'profileType': 'IOS_APP_STORE'},
        'relationships': {
            'bundleId': {'data': {'type': 'bundleIds', 'id': app_id['id']}},
            'certificates': {'data': [{'type': 'certificates', 'id': nuevo['id']}]},
        },
    }})
    if respuesta[0] >= 300:
        pide('DELETE', f"/certificates/{nuevo['id']}")
    perfil = exige(respuesta, 'No se pudo hacer el perfil')['data']
    for nombre, texto in {
        'certificado.cer': nuevo['attributes']['certificateContent'],
        'perfil.mobileprovision': perfil['attributes']['profileContent'],
    }.items():
        with open(en(nombre), 'wb') as f:
            f.write(base64.b64decode(texto))
    print(f"Certificado y perfil listos (vencen {nuevo['attributes'].get('expirationDate', '?')[:10]}).")


def preparar():
    app_id = busca()
    if app_id is None:
        exige(pide('POST', '/bundleIds', {'data': {
            'type': 'bundleIds',
            'attributes': {'identifier': PAQUETE, 'name': 'Panaderoso', 'platform': 'IOS'},
        }}), 'No se pudo dar de alta el nombre de la app')
        app_id = busca() or falla('Se dio de alta el nombre de la app, pero no aparece. Corre esto otra vez.')
        print(f'Se dio de alta {PAQUETE}.')
    equipo = app_id['attributes'].get('seedId') or ''
    print(f'{PAQUETE} está en la cuenta (equipo {equipo}).')

    puestos = {d['attributes']['capabilityType'] for d in exige(
        pide('GET', f"/bundleIds/{app_id['id']}/bundleIdCapabilities"), 'No se pudieron leer los permisos')['data']}
    for permiso in PERMISOS:
        if permiso in puestos:
            print(f'{permiso}: ya estaba.')
            continue
        exige(pide('POST', '/bundleIdCapabilities', {'data': {
            'type': 'bundleIdCapabilities',
            'attributes': {'capabilityType': permiso, 'settings': []},
            'relationships': {'bundleId': {'data': {'type': 'bundleIds', 'id': app_id['id']}}},
        }}), f'No se pudo prender {permiso}')
        print(f'{permiso}: listo.')

    filtro = urllib.parse.urlencode({'filter[bundleId]': PAQUETE})
    fichas = exige(pide('GET', f'/apps?{filtro}'), 'No se pudo leer App Store Connect')['data']
    ficha = any(d['attributes'].get('bundleId') == PAQUETE for d in fichas)
    print('La ficha ya existe en App Store Connect.' if ficha else 'Falta crear la ficha en App Store Connect.')
    if 'GITHUB_OUTPUT' in os.environ:
        with open(os.environ['GITHUB_OUTPUT'], 'a') as f:
            f.write(f"equipo={equipo}\nficha={'si' if ficha else 'no'}\n")


if __name__ == '__main__':
    if sys.argv[1:2] == ['llave'] and len(sys.argv) == 3:
        guardar(sys.argv[2], llave_pem())
    elif sys.argv[1:2] == ['certificado'] and len(sys.argv) == 3:
        certificado(sys.argv[2])
    elif sys.argv[1:] == ['preparar']:
        preparar()
    else:
        sys.exit(__doc__)
