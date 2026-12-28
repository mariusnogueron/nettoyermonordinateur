import Darwin
import Foundation

@testable import Moteur

/// Un Mac fabriqué dans un dossier jetable : même arborescence, aucun vrai fichier.
final class FauxMac {
  let racine: String
  var lieux: Lieux

  init(_ base: String = NSTemporaryDirectory(), volume: String = Lieux.duMac.volume) {
    racine = vraiChemin(base)! + "/nettoyermonordinateur-essai-" + UUID().uuidString.prefix(8)
    lieux = Lieux(
      maison: racine + "/maison", temporaires: racine + "/var/T", caches: racine + "/var/C", clones: racine + "/var/X", tmp: racine + "/tmp",
      applications: [racine + "/Applications"], volume: volume)
    for d in [lieux.maison, lieux.temporaires, lieux.caches, lieux.clones, lieux.tmp, lieux.applications[0]] { dossier(d) }
  }

  deinit { try? FileManager.default.removeItem(atPath: racine) }

  func dossier(_ chemin: String) { try! FileManager.default.createDirectory(atPath: chemin, withIntermediateDirectories: true) }

  /// Un fichier de `ko` kilo-octets au contenu unique, pour qu'aucun disque ne le compresse.
  @discardableResult
  func fichier(_ chemin: String, ko: Int = 64, jours: Double = 0) -> String {
    let c = chemin.hasPrefix("/") ? chemin : lieux.chezMoi(chemin)
    dossier((c as NSString).deletingLastPathComponent)
    var octets = Data(count: ko << 10)
    octets.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
    try! octets.write(to: URL(fileURLWithPath: c))
    if jours > 0 { vieillir(c, jours) }
    return c
  }

  /// La date de modification se choisit ; celle de changement, non. Les essais d'âge jouent donc sur la date du jour.
  func vieillir(_ chemin: String, _ jours: Double) {
    let quand = timeval(tv_sec: Int(Date().timeIntervalSince1970 - jours * 86400), tv_usec: 0)
    utimes(chemin, [quand, quand])
  }

  func cloner(_ de: String, _ vers: String) {
    dossier((vers as NSString).deletingLastPathComponent)
    precondition(clonefile(de, vers, 0) == 0, String(cString: strerror(errno)))
  }

  func app(_ nom: String, _ identifiant: String, dans dossier: String? = nil) -> Appli {
    let chemin = (dossier ?? lieux.applications[0]) + "/\(nom).app"
    self.dossier(chemin + "/Contents/MacOS")
    (["CFBundleIdentifier": identifiant, "CFBundleShortVersionString": "1.0"] as NSDictionary).write(toFile: chemin + "/Contents/Info.plist", atomically: true)
    return Appli(chemin)!
  }

  func existe(_ chemin: String) -> Bool { access(chemin.hasPrefix("/") ? chemin : lieux.chezMoi(chemin), F_OK) == 0 }

  /// Tout ce qu'il contient, pour comparer avant et après.
  func inventaire() -> Set<String> { Set(FileManager.default.enumerator(atPath: racine)!.allObjects as! [String]) }

  func analyser(_ occupation: Occupation = Occupation(prises: []), dans jours: Double = 0) -> Resultat {
    let regles = Catalogue(lieux: lieux, apps: Applications.installees(lieux.applications), occupation: occupation).regles()
    return Analyse(lieux, minimum: 1, petit: 0, fils: 4).lancer(regles, occupation, Date().addingTimeInterval(jours * 86400))
  }

  func balai(_ occupation: Occupation = Occupation(prises: [])) -> Balai {
    let corbeille = racine + "/corbeille"
    dossier(corbeille)
    return Balai(lieux, relever: { occupation }) { chemin in
      let vers = corbeille + "/" + UUID().uuidString
      try FileManager.default.moveItem(atPath: chemin, toPath: vers)
      return vers
    }
  }
}

extension Element {
  var lot: Lot { Lot(titre: titre, sort: sort, octets: octets, chemins: morceaux.flatMap(\.chemins)) }
}
