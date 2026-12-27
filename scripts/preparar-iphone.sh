#!/usr/bin/env bash
# Prepara Firebase y el mapa para la app de iPhone — se corre UNA sola vez en Cloud Shell.
#
#   bash scripts/preparar-iphone.sh
#
# Qué hace (se puede correr otra vez sin problema: lo que ya existe se deja igual):
#   1. Prende el mapa de Google para iPhone.
#   2. Da de alta la app de iPhone en Firebase (mx.panaderoso.pedidos).
#   3. Limita su llave de Firebase para que solo sirva en esta app.
#   4. Crea la llave del mapa para iPhone (solo sirve en esta app y solo para el mapa).
# Al final imprime tres datos para pegárselos a Claude. No son secretos: van dentro de la
# app, igual que los de Android.
# No cambia nada de la app de Android ni de la página web, y no ocupa la cuenta de Apple.
set -uo pipefail

P=panaderoso
BUNDLE=mx.panaderoso.pedidos

paso() { echo; echo "==> $*"; }
falla() { echo "!! $*" >&2; exit 1; }

gcloud config set project "$P" >/dev/null 2>&1 || falla "No se pudo elegir el proyecto $P en gcloud."
command -v firebase >/dev/null || falla "Falta la herramienta firebase (npm install -g firebase-tools)."

paso "1/4 Prendiendo el mapa para iPhone (tarda un minuto)…"
gcloud services enable maps-ios-backend.googleapis.com apikeys.googleapis.com --project "$P" \
  || falla "No se pudo prender el servicio del mapa."

paso "2/4 App de iPhone en Firebase…"
# El número de la app que ya exista con este nombre de paquete (vacío si no hay).
app_id() {
  firebase apps:list IOS --project "$P" --json 2>/dev/null \
    | jq -r --arg b "$BUNDLE" '[.result[]? | select((.bundleId // .namespace) == $b)][0].appId // empty'
}
APP_ID=$(app_id)
if [ -z "$APP_ID" ]; then
  firebase apps:create IOS "Panaderoso iPhone" --bundle-id "$BUNDLE" --project "$P" >/dev/null \
    || falla "No se pudo crear la app de iPhone. Si dice que entres a tu cuenta: firebase login --no-localhost"
  APP_ID=$(app_id)
fi
[ -n "$APP_ID" ] || falla "No encontré la app de iPhone."
echo "App de iPhone: $APP_ID"
API_KEY=$(firebase apps:sdkconfig IOS "$APP_ID" --project "$P" --json 2>/dev/null \
  | jq -r '.result.fileContents // empty' | tr -d '\r\n' \
  | sed -n 's/.*<key>API_KEY<\/key>[[:space:]]*<string>\([^<]*\)<\/string>.*/\1/p')
[ -n "$API_KEY" ] || falla "No pude leer la llave de la app de iPhone."

paso "3/4 Limitando la llave de Firebase a esta app…"
KEY_NAME=$(gcloud services api-keys lookup "$API_KEY" --project "$P" --format='value(name)' 2>/dev/null)
KEY_TITLE=$([ -n "$KEY_NAME" ] && gcloud services api-keys describe "$KEY_NAME" --format='value(displayName)' 2>/dev/null)
case "$KEY_TITLE" in
  iOS\ key*)
    gcloud services api-keys update "$KEY_NAME" --allowed-bundle-ids="$BUNDLE" >/dev/null \
      && echo "Listo: $KEY_TITLE" || echo "(No se pudo limitar; la app funciona igual y se puede hacer después.)" ;;
  *)
    # Firebase a veces reusa la llave de otra app: esa no se toca, para no romper nada.
    echo "(La llave es \"${KEY_TITLE:-desconocida}\": se deja como está.)" ;;
esac

paso "4/4 Llave del mapa para iPhone…"
maps_name() {
  gcloud services api-keys list --project "$P" \
    --filter='displayName="Mapa iPhone Panaderoso"' --format='value(name)' 2>/dev/null | head -1
}
MAPS_NAME=$(maps_name)
if [ -z "$MAPS_NAME" ]; then
  gcloud services api-keys create --project "$P" --display-name="Mapa iPhone Panaderoso" \
    --api-target=service=maps-ios-backend.googleapis.com --allowed-bundle-ids="$BUNDLE" >/dev/null \
    || falla "No se pudo crear la llave del mapa."
  MAPS_NAME=$(maps_name)
fi
MAPS_KEY=$(gcloud services api-keys get-key-string "$MAPS_NAME" --format='value(keyString)')
[ -n "$MAPS_KEY" ] || falla "No pude leer la llave del mapa."

echo
echo "================  LISTO  ================"
echo "Copia estas 3 líneas y pégaselas a Claude:"
echo
echo "IOS_APP_ID=$APP_ID"
echo "IOS_API_KEY=$API_KEY"
echo "IOS_MAPS_KEY=$MAPS_KEY"
echo "========================================="
