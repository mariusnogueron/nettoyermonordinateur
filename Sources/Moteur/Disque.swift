/// Le disque et les dossiers où vit tout ce qu'on nettoie. Les essais en fabriquent de faux, dans un dossier à eux.
import Darwin
import Foundation

public struct Lieux: Sendable {
  public var maison: String
  /// Les trois dossiers que macOS donne à chaque utilisateur sous /var/folders : temporaires, caches, clones des navigateurs.
  public var temporaires: String
  public var caches: String
  public var clones: String
  public var tmp: String
  public var applications: [String]
  /// Le volume des données : tout ce qui n'est pas macOS lui-même.
  public var volume: String
  /// Vrai avec l'accès complet au disque. Sans lui, macOS cache la corbeille, et arrête l'app pour demander la permission à chaque dossier
  /// personnel et à chaque app voisine : on les laisse alors de côté.
  public var complet = true

  public init(maison: String, temporaires: String, caches: String, clones: String, tmp: String, applications: [String], volume: String) {
    self.maison = maison
    self.temporaires = temporaires
    self.caches = caches
    self.clones = clones
    self.tmp = tmp
    self.applications = applications
    self.volume = volume
  }

  public static let duMac: Lieux = {
    let maison = NSHomeDirectory()
    let caches = dossierDuSysteme(_CS_DARWIN_USER_CACHE_DIR)
    return Lieux(
      maison: maison, temporaires: dossierDuSysteme(_CS_DARWIN_USER_TEMP_DIR), caches: caches,
      clones: (caches as NSString).deletingLastPathComponent + "/X", tmp: "/private/tmp",
      applications: ["/Applications", maison + "/Applications"], volume: "/System/Volumes/Data")
  }()

  public func chezMoi(_ chemin: String) -> String { maison + "/" + chemin }
}

/// Le vrai chemin, sans barre à la fin ni lien : /var est un lien vers /private/var.
private func dossierDuSysteme(_ lequel: Int32) -> String {
  var b = [CChar](repeating: 0, count: Int(PATH_MAX))
  confstr(lequel, &b, b.count)
  return vraiChemin(String(cString: b)) ?? String(cString: b)
}

extension StringProtocol where SubSequence == Substring, UTF8View: BidirectionalCollection {
  /// Le dossier au-dessus de ce chemin absolu, ou rien s'il est à la racine. `NSString` le dit aussi, mais rend un texte que Swift doit
  /// ensuite relire lettre par lettre : sur des milliers de chemins, cela se voit.
  var dossier: Substring? { utf8.lastIndex(of: UInt8(ascii: "/")).flatMap { $0 > startIndex ? self[..<$0] : nil } }
}

public func vraiChemin(_ chemin: String) -> String? {
  guard let r = realpath(chemin, nil) else { return nil }
  defer { free(r) }
  return String(cString: r)
}

public struct Disque: Sendable, Equatable {
  public let total: Int64
  /// Ce qui est vraiment libre maintenant.
  public let libre: Int64
  /// Ce que le Finder annonce : il y ajoute ce que macOS peut libérer seul.
  public let annonce: Int64

  public static func lire(_ chemin: String = Lieux.duMac.volume) -> Disque {
    let v = try? URL(fileURLWithPath: chemin).resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
    let libre = libre(chemin)
    return Disque(total: Int64(v?.volumeTotalCapacity ?? 0), libre: libre, annonce: max(libre, v?.volumeAvailableCapacityForImportantUsage ?? 0))
  }

  /// Seulement ce qui est libre. macOS le sait sans chercher ; ce qu'annonce le Finder, il le demande à un autre programme, et l'affichage
  /// attendrait la réponse.
  public static func libre(_ chemin: String) -> Int64 {
    var s = statfs()
    return statfs(chemin, &s) == 0 ? Int64(s.f_bavail) * Int64(s.f_bsize) : 0
  }

  /// Le même disque, avec cette place libre.
  public func avec(libre: Int64) -> Disque { Disque(total: total, libre: libre, annonce: annonce + libre - self.libre) }
}

extension Int64 {
  /// « 71,3 Go ». En milliers, comme le Finder.
  public var enOctets: String {
    let unites: [(Double, String, Int)] = [(1e12, "To", 2), (1e11, "Go", 0), (1e9, "Go", 1), (1e6, "Mo", 0), (1e3, "Ko", 0)]
    let v = Double(self)
    // 999,96 Mo s'écrirait « 1000 Mo » : passé la moitié du dernier chiffre, c'est l'unité du dessus.
    for (taille, nom, decimales) in unites where v >= taille * 0.9995 {
      let diviseur = taille == 1e11 ? 1e9 : taille
      return "\((v / diviseur).enFrancais(decimales))\u{A0}\(nom)"
    }
    return self > 0 ? "\(self)\u{A0}octets" : "0\u{A0}Ko"
  }
}

extension Double {
  func enFrancais(_ decimales: Int) -> String {
    formatted(.number.precision(.fractionLength(decimales)).locale(Locale(identifier: "fr_FR")))
  }
}

extension Int {
  /// « 1 204 000 ».
  public var enFrancais: String { formatted(.number.locale(Locale(identifier: "fr_FR"))) }
  /// « 1 fichier », « 12 fichiers ».
  public func fois(_ nom: String) -> String { "\(enFrancais) \(nom)\(self > 1 ? "s" : "")" }
}
