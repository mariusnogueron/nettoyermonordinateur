#!/bin/bash
# Construit « NettoyerMonOrdinateur.app » et la pose dans Applications. Il faut les outils de ligne de commande d'Apple
# (`xcode-select --install`), pas Xcode.
#
#   mac/construire.sh              construit et installe dans /Applications
#   mac/construire.sh <dossier>    construit dans ce dossier, sans installer
#
# macOS attache l'accès complet au disque à cette construction précise : après une nouvelle, il faut le redonner dans Réglages.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=1.0
ID=fr.mariusnogueron.nettoyermonordinateur

atelier=$(mktemp -d)
trap 'rm -rf "$atelier"' EXIT
app="$atelier/NettoyerMonOrdinateur.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/fr.lproj"

swift build -c release --product NettoyerMonOrdinateur
cp "$(swift build -c release --show-bin-path)/NettoyerMonOrdinateur" "$app/Contents/MacOS/"
strip -x "$app/Contents/MacOS/NettoyerMonOrdinateur"
sed -e "s|@VERSION@|$VERSION|" -e "s|@DATE@|$(date +%Y%m%d%H%M)|" mac/Info.plist >"$app/Contents/Info.plist"
# Un dossier de langue, même vide : sans lui, macOS écrit ses propres menus en anglais.
: >"$app/Contents/Resources/fr.lproj/InfoPlist.strings"

images=$atelier/NettoyerMonOrdinateur.iconset
mkdir "$images"
# macOS réduit lui-même : les tailles 16 et 32 d'une icône sans transparence s'abîment dans ce format.
for t in 128 256 512; do
  sips -s format png -z $t $t mac/icone.png --out "$images/icon_${t}x$t.png" >/dev/null
  sips -s format png -z $((t * 2)) $((t * 2)) mac/icone.png --out "$images/icon_${t}x$t@2x.png" >/dev/null
done
iconutil -c icns -o "$app/Contents/Resources/NettoyerMonOrdinateur.icns" "$images"

# Signée ici même : elle ne sort pas de ce Mac.
codesign --force --sign - "$app" 2>/dev/null
codesign --verify --strict "$app"

vers=${1:-/Applications}
mkdir -p "$vers"
empreinte() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
ancienne=$(empreinte "$vers/NettoyerMonOrdinateur.app" || true)
rm -rf "$vers/NettoyerMonOrdinateur.app"
ditto "$app" "$vers/NettoyerMonOrdinateur.app"
echo "NettoyerMonOrdinateur $VERSION est dans $vers."
if [ $# -eq 0 ] && [ -n "$ancienne" ] && [ "$ancienne" != "$(empreinte "$app")" ]; then
  # L'ancienne autorisation resterait affichée comme active, sans l'être.
  tccutil reset SystemPolicyAllFiles "$ID" >/dev/null || true
  echo "Redonne-lui l'accès complet au disque : Réglages, Confidentialité et sécurité, Accès complet au disque."
fi
