#!/bin/bash
# Firma otra vez la app que exportó Xcode, con un certificado propio y una regla que no lleva el
# nombre del dueño de la cuenta. Hace falta porque el nombre trae acentos: la firma normal los
# escribe distinto que el certificado y App Store Connect la rechaza ("Invalid Signature").
#
#   scripts/firmar-iphone.sh CARPETA_CON_IPA CARPETA_DEL_CERTIFICADO SALIDA.ipa
# La carpeta del certificado la hace "python3 scripts/apple.py certificado".
set -euo pipefail
origen=$1 cert=$2 salida=$3
trabajo=$(mktemp -d)
llavero="$trabajo/firma.keychain-db"
clave=$(openssl rand -hex 16)
antes=$(security list-keychains -d user | tr -d '"')
trap 'security list-keychains -d user -s $antes; security delete-keychain "$llavero"; rm -rf "$trabajo"' EXIT

security create-keychain -p "$clave" "$llavero"
security set-keychain-settings -lut 3600 "$llavero"
security unlock-keychain -p "$clave" "$llavero"
/usr/bin/openssl x509 -inform DER -in "$cert/certificado.cer" -out "$trabajo/cert.pem"
/usr/bin/openssl pkcs12 -export -inkey "$cert/llave.pem" -in "$trabajo/cert.pem" -out "$trabajo/cert.p12" -passout "pass:$clave"
security import "$trabajo/cert.p12" -k "$llavero" -P "$clave" -T /usr/bin/codesign >/dev/null
# El certificado intermedio de Apple, por si la Mac no lo trae.
curl -fsS https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer -o "$trabajo/wwdr.cer"
security import "$trabajo/wwdr.cer" -k "$llavero" >/dev/null 2>&1 || true
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$clave" "$llavero" >/dev/null
# shellcheck disable=SC2086
security list-keychains -d user -s "$llavero" $antes
identidad=$(security find-identity -v -p codesigning "$llavero" | awk '/1\)/{print $2; exit}')
[ -n "$identidad" ] || { echo "::error::El certificado nuevo no quedó listo para firmar"; exit 1; }

mkdir "$trabajo/app"
ditto -x -k "$origen"/*.ipa "$trabajo/app"
app=$(echo "$trabajo"/app/Payload/*.app)
codesign -d --entitlements - --xml "$app" > "$trabajo/permisos.plist" 2>/dev/null
equipo=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.developer.team-identifier' "$trabajo/permisos.plist")
echo "designated => anchor apple generic and certificate leaf[subject.OU] = \"$equipo\" and certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */" > "$trabajo/regla.txt"

firma() { codesign --force --keychain "$llavero" --sign "$identidad" -r "$trabajo/regla.txt" --generate-entitlement-der "$@"; }
cp "$cert/perfil.mobileprovision" "$app/embedded.mobileprovision"
for marco in "$app"/Frameworks/*; do firma "$marco"; done
firma --entitlements "$trabajo/permisos.plist" "$app"

codesign --verify --deep --strict --verbose=2 "$app"
codesign -d -r- "$app"
rm -f "$salida"
(cd "$trabajo/app" && ditto -c -k --sequesterRsrc . "$salida")
echo "Firmada de nuevo: $salida"
