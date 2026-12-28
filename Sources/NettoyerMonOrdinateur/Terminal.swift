import Foundation
import Moteur

/// Le résultat de l'analyse en texte. Lit, et ne supprime rien.
func analyserDansLeTerminal(detail: Bool) {
  var lieux = Lieux.duMac
  lieux.complet = Acces.complet()
  let a = Analyse(lieux)
  let r = a.lancer()
  let d = Disque.lire()
  if !lieux.complet { print("Sans l’accès complet au disque\u{A0}: la corbeille, les téléchargements, Docker et Unity ne sont pas regardés.") }
  print("\(d.libre.enOctets) libres sur \(d.total.enOctets) (le Finder annonce \(d.annonce.enOctets))")
  for sur in [true, false] {
    let siens = r.elements.filter { $0.sansRisque == sur }
    let possibles = siens.filter { $0.ouverte == nil }.reduce(into: Set<Int>()) { $0.formUnion($1.choix) }
    print("\n\(sur ? "Sans risque" : "À vérifier") : \(r.octets(possibles).enOctets)")
    for e in siens {
      let note = e.ouverte.map { " (\($0.nom) est ouvert)" } ?? (e.laisses > 0 ? " (\(e.laisses.fois("laissé")), \(e.laissesPar ?? "") s’en sert)" : "")
      print("  \(e.octets.enOctets.padding(toLength: 9, withPad: " ", startingAt: 0)) \(e.titre)\(note)")
      if detail { for m in e.morceaux.prefix(10) { print("              \(m.octets.enOctets)  \(m.nom)") } }
    }
  }
  print("\n\(a.avancement.enFrancais) éléments lus en \(Int(r.duree.rounded())) s")
}
