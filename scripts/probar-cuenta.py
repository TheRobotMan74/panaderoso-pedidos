#!/usr/bin/env python3
"""Entra con la cuenta de prueba de los revisores de Apple, igual que la app de iPhone.

Lo corre .github/workflows/ficha-iphone.yml antes de subir la ficha: si la contraseña del
secreto APPLE_DEMO_CLAVE está mal, Apple no puede entrar y rechaza la app.
"""
import datetime
import json
import os
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
MOTIVOS = {
    'INVALID_LOGIN_CREDENTIALS': 'la contraseña del secreto APPLE_DEMO_CLAVE no es la de esa cuenta (o la cuenta no existe)',
    'USER_DISABLED': 'la cuenta está desactivada en Firebase',
    'TOO_MANY_ATTEMPTS_TRY_LATER': 'hubo muchos intentos; espera un rato y vuelve a correrla',
}


def falla(texto):
    print(f'::error::Cuenta de prueba: {texto}')
    sys.exit(1)


def pide(url, cuerpo=None, **encabezados):
    req = urllib.request.Request(
        url,
        data=json.dumps(cuerpo).encode() if cuerpo else None,
        headers={'Content-Type': 'application/json', **encabezados},
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.loads(r.read() or b'{}')
    except urllib.error.HTTPError as e:
        try:
            motivo = json.loads(e.read())['error']['message']
        except (ValueError, KeyError, TypeError):
            motivo = f'error {e.code}'
        falla(MOTIVOS.get(motivo.split(' ')[0], motivo))


correo = (RAIZ / 'tienda/iphone/textos/review_information/demo_user.txt').read_text().strip()
clave = os.environ.get('APPLE_DEMO_CLAVE', '')
if not clave:
    falla('falta el secreto APPLE_DEMO_CLAVE.')

datos = (RAIZ / 'lib/firebase_options.dart').read_text().split('static const ios =')[1]
llave = re.search(r"apiKey: '([^']+)'", datos).group(1)
paquete = re.search(r"iosBundleId: '([^']+)'", datos).group(1)
documentos = 'https://firestore.googleapis.com/v1/projects/panaderoso/databases/(default)/documents'
cuentas = 'https://identitytoolkit.googleapis.com/v1/accounts'
iphone = {'X-Ios-Bundle-Identifier': paquete}

entrada = pide(f'{cuentas}:signInWithPassword?key={llave}',
               {'email': correo, 'password': clave, 'returnSecureToken': True}, **iphone)
cuenta = pide(f'{cuentas}:lookup?key={llave}', {'idToken': entrada['idToken']}, **iphone)['users'][0]
pase = {'Authorization': f"Bearer {entrada['idToken']}"}
perfil = pide(f"{documentos}/users/{entrada['localId']}", **pase).get('fields', {})


def si(campos, nombre):
    return campos.get(nombre, {}).get('booleanValue') is True


if si(perfil, 'bloqueado'):
    falla('está bloqueada en la app; desbloquéala en Clientes.')
if si(perfil, 'correoPorConfirmar') and not cuenta.get('emailVerified'):
    falla('le falta confirmar su correo, así que no puede hacer pedidos.')
if 'role' in perfil and perfil['role'].get('stringValue'):
    falla('no es una cuenta de cliente.')
print('La cuenta de prueba entra bien y puede pedir.')

# El día de hoy en Monterrey (UTC-6 todo el año).
hoy = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=6)).date().isoformat()
dias, pagina = [], ''
while True:
    parte = pide(f'{documentos}/deliveryDays?pageSize=300&pageToken={pagina}', **pase)
    dias += parte.get('documents', [])
    pagina = parte.get('nextPageToken', '')
    if not pagina:
        break
abiertos = [d for d in dias
            if d['name'].rsplit('/', 1)[1][:10] >= hoy and si(d['fields'], 'open') and not si(d['fields'], 'closed')]
if abiertos:
    print(f'Días abiertos para pedir: {len(abiertos)}.')
else:
    print('::warning::No hay ningún día abierto: los revisores de Apple no van a poder terminar un pedido.')
