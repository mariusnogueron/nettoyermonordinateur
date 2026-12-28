#!/bin/bash
# Photographie les écrans de l'app et presse ses boutons, dans une fenêtre jamais affichée.
#
#   ./captures.sh nettoyage|disque|applications <dossier> [--sans-acces] [--haut N]   ce Mac, en lecture seule
#   ./captures.sh -fenetre <dossier>                                                  la vraie fenêtre, celle de l'app livrée
#   ./captures.sh parcours <dossier>                                                  un disque fabriqué : tout s'y supprime pour de vrai
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --scratch-path .build/captures -Xswiftc -DCAPTURES 2>&1 | grep -E 'error|Compiling|Build' | tail -5
executable=.build/captures/release/NettoyerMonOrdinateur
if [ "$1" = -fenetre ]; then
  # SwiftUI n'ouvre de fenêtre qu'à une app dans son paquet. Celui-ci n'a ni icône dans le Dock, ni l'identifiant de la vraie.
  essai=.build/captures/Essai.app
  mkdir -p $essai/Contents/MacOS
  sed -e 's|nettoyermonordinateur</string>|nettoyermonordinateur.essai</string>|' -e 's|</dict>|<key>LSUIElement</key><true/></dict>|' mac/Info.plist >$essai/Contents/Info.plist
  cp $executable $essai/Contents/MacOS/
  codesign --force --sign - $essai 2>/dev/null
  executable=$essai/Contents/MacOS/NettoyerMonOrdinateur
fi
$executable "$@"
