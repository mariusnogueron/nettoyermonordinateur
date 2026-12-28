#!/bin/bash
# Lance les essais. Sans Xcode, les outils de ligne de commande d'Apple ont bien Swift Testing, mais `swift test` seul ne le trouve pas,
# et finit sans rien lancer ni rien dire : d'où ces options.
#
#   ./essais.sh                    tous les essais
#   ./essais.sh --filter Garde     ceux dont le nom contient « Garde »
set -euo pipefail
cd "$(dirname "$0")"
options=()
outils=$(xcode-select -p)
if [ -d "$outils/Library/Developer/Frameworks/Testing.framework" ]; then
  cadres=$outils/Library/Developer/Frameworks
  options=(-Xswiftc -F -Xswiftc "$cadres" -Xswiftc -plugin-path -Xswiftc "$outils/usr/lib/swift/host/plugins/testing"
    -Xlinker -F -Xlinker "$cadres" -Xlinker -rpath -Xlinker "$cadres" -Xlinker -rpath -Xlinker "$outils/Library/Developer/usr/lib")
fi
# Un dossier de construction à part : ces options feraient tout recompiler à chaque passage d'une commande à l'autre.
swift test --scratch-path .build/essais --disable-xctest "${options[@]}" "$@"
