/// Sans argument, l'app. Avec `--analyse`, la même analyse dans le terminal, qui ne supprime rien.
import Darwin
import Foundation
import Moteur

// macOS ne donne que 256 fichiers ouverts à une app : trop peu pour descendre dans des dossiers profonds sur plusieurs fils.
var limite = rlimit()
getrlimit(RLIMIT_NOFILE, &limite)
limite.rlim_cur = min(8192, limite.rlim_max)
setrlimit(RLIMIT_NOFILE, &limite)

let arguments = CommandLine.arguments.dropFirst()
#if CAPTURES
  MainActor.assumeIsolated { Banc.lancer(Array(arguments)) }
#else
  if arguments.contains("--analyse") {
    analyserDansLeTerminal(detail: arguments.contains("--detail"))
  } else {
    NettoyerMonOrdinateur.main()
  }
#endif
