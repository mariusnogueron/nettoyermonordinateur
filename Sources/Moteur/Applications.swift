/// Les apps installées, et ce qu'elles laissent dans la Bibliothèque quand on jette seulement leur icône.
import Foundation

public struct Appli: Identifiable, Hashable, Sendable {
  public let identifiant: String
  public let nom: String
  public let version: String
  public let chemin: String
  /// Son désinstalleur, s'il est posé à côté d'elle. Adobe en a un : jeter l'app à la main laisse Creative Cloud croire qu'elle est là.
  public let desinstalleur: String?
  /// Ce qui s'en va avec elle : son dossier quand il n'est qu'à elle, sinon elle seule.
  public let racine: String
  public var id: String { chemin }

  /// « Adobe Illustrator 2027 » plutôt que « Adobe Illustrator », quand seul son dossier dit la version.
  /// Installée par un administrateur : macOS demandera un mot de passe pour la retirer. On lit les droits plutôt que d'essayer : sans
  /// l'accès complet, macOS refuse toutes les apps de la même façon.
  public var protegee: Bool {
    var s = stat()
    guard stat(racine, &s) == 0, s.st_uid != getuid() else { return false }
    var groupes = [gid_t](repeating: 0, count: Int(NGROUPS_MAX))
    let combien = Int(max(0, getgroups(NGROUPS_MAX, &groupes)))
    return s.st_mode & S_IWOTH == 0 && !(s.st_mode & S_IWGRP != 0 && groupes.prefix(combien).contains(s.st_gid))
  }
  public var titre: String { donneSonNom ? (racine as NSString).lastPathComponent : nom }
  /// Dans un dossier à plusieurs apps, la principale est celle dont il porte le nom.
  var donneSonNom: Bool { racine != chemin && (racine as NSString).lastPathComponent.contains(nom) }

  init?(_ chemin: String) {
    guard let fiche = NSDictionary(contentsOfFile: chemin + "/Contents/Info.plist"), let identifiant = fiche["CFBundleIdentifier"] as? String else { return nil }
    self.identifiant = identifiant
    self.chemin = chemin
    nom = ((chemin as NSString).lastPathComponent as NSString).deletingPathExtension
    version = fiche["CFBundleShortVersionString"] as? String ?? fiche["CFBundleVersion"] as? String ?? ""
    let dossier = (chemin as NSString).deletingLastPathComponent
    // À la racine d'/Applications, un désinstalleur est celui d'une autre.
    let voisins = (dossier as NSString).lastPathComponent == "Applications" ? [] : (try? FileManager.default.contentsOfDirectory(atPath: dossier)) ?? []
    desinstalleur = voisins.first { n in ["désinstaller", "uninstall"].contains { n.precomposedStringWithCanonicalMapping.lowercased().contains($0) } }
      .map { dossier + "/" + $0 }
    racine = desinstalleur != nil || (dossier as NSString).lastPathComponent == nom ? dossier : chemin
  }

  public init(identifiant: String, nom: String, version: String = "", chemin: String) {
    self.identifiant = identifiant
    self.nom = nom
    self.version = version
    self.chemin = chemin
    desinstalleur = nil
    racine = chemin
  }
}

public struct Applications: Sendable {
  public let toutes: [Appli]
  private let parIdentifiant: [String: Appli]
  private let parNom: [String: Appli]

  public init(_ apps: [Appli]) {
    toutes = apps
    parIdentifiant = Dictionary(apps.map { ($0.identifiant.lowercased(), $0) }) { a, _ in a }
    parNom = Dictionary(apps.map { ($0.nom.lowercased(), $0) }) { a, _ in a }
  }

  /// Cherche les apps dans ces dossiers et leurs sous-dossiers, sans entrer dans les apps elles-mêmes.
  public static func installees(_ dossiers: [String]) -> Applications {
    func chercher(_ dossier: String, _ reste: Int) -> [String] {
      let noms = (try? FileManager.default.contentsOfDirectory(atPath: dossier)) ?? []
      return noms.flatMap { nom -> [String] in
        let chemin = dossier + "/" + nom
        if nom.hasSuffix(".app") { return [chemin] }
        guard reste > 0, !nom.hasPrefix("."), !nom.contains("."), estUnDossier(chemin) else { return [] }
        return chercher(chemin, reste - 1)
      }
    }
    return Applications(enParallele(dossiers.flatMap { chercher($0, 2) }) { Appli($0) }.compactMap { $0 })
  }

  /// L'app à qui appartient un dossier de la Bibliothèque, d'après son nom : un identifiant (« com.hnc.Discord »), celui d'un de ses
  /// morceaux (« com.hnc.Discord.helper »), ou le nom de l'app.
  func proprietaire(_ dossier: String) -> Appli? {
    let nom = dossier.lowercased()
    if let a = parNom[nom] ?? parIdentifiant[nom] { return a }
    var morceaux = nom.split(separator: ".")
    while morceaux.count > 2 {
      morceaux.removeLast()
      if let a = parIdentifiant[morceaux.joined(separator: ".")] { return a }
    }
    return nil
  }

  /// Ce que chacune de ces apps a posé dans la Bibliothèque, lue une seule fois pour toutes.
  public func restes(de apps: [Appli], _ lieux: Lieux) -> [[String]] {
    let elements = enParallele(Self.dossiers) { dossier -> [(chemin: String, nom: String)] in
      let chemin = lieux.chezMoi("Library/" + dossier)
      return ((try? FileManager.default.contentsOfDirectory(atPath: chemin)) ?? []).map { (chemin + "/" + $0, $0) }
    }.flatMap { $0 }.map { ($0.chemin, $0.nom, $0.nom.lowercased()) }
    return enParallele(apps) { restes(de: $0, parmi: elements) }
  }

  /// On ne prend que des noms exacts : « Notion » ne doit pas emporter « Notion Calendar ».
  private func restes(de app: Appli, parmi elements: [(chemin: String, nom: String, bas: String)]) -> [String] {
    let id = app.identifiant.lowercased(), nom = app.nom.lowercased()
    // Deux versions de la même app se partagent ces dossiers : ils partent avec la dernière.
    let jumelles = toutes.filter { $0.chemin != app.chemin }
    if id.hasPrefix("com.apple.") || jumelles.contains(where: { $0.identifiant.lowercased() == id }) { return [] }
    let nomPris = jumelles.contains { $0.nom.lowercased() == nom }
    func aElle(_ element: String, _ e: String) -> Bool {
      if e == id || e.hasPrefix(id + ".") { return proprietaire(element).map { $0.chemin == app.chemin } ?? true }
      // « group.net.whatsapp.WhatsApp.shared », « S8EX82NJP6.com.macpaw.CleanMyMac5 »
      if e.hasSuffix("." + id) || e.contains("." + id + ".") { return true }
      return !nomPris && nom.count > 3 && e == nom
    }
    return elements.filter { aElle($0.nom, $0.bas) }.map(\.chemin).sorted()
  }

  private static let dossiers = [
    "Application Support", "Caches", "Containers", "Group Containers", "HTTPStorages", "LaunchAgents", "Logs", "Preferences",
    "Saved Application State", "WebKit", "Application Scripts",
  ]

  /// Les dossiers d'apps qui ne sont plus là. Seulement ceux qui portent un identifiant complet : un nom seul ne prouve rien.
  public func orphelins(_ lieux: Lieux, connue: (String) -> Bool) -> [(identifiant: String, chemins: [String])] {
    var trouves: [String: [String]] = [:]
    for dossier in ["Application Support", "Caches", "Containers", "HTTPStorages", "WebKit", "Saved Application State"] {
      let chemin = lieux.chezMoi("Library/" + dossier)
      for element in (try? FileManager.default.contentsOfDirectory(atPath: chemin)) ?? [] {
        var id = element
        for fin in [".savedState", ".binarycookies", ".ShipIt"] where id.hasSuffix(fin) { id.removeLast(fin.count) }
        guard Self.ressembleAUnIdentifiant(id), !id.lowercased().hasPrefix("com.apple."), proprietaire(id) == nil, !connue(id) else { continue }
        trouves[id, default: []].append(chemin + "/" + element)
      }
    }
    return trouves.map { ($0.key, $0.value.sorted()) }.sorted { $0.0 < $1.0 }
  }

  static func ressembleAUnIdentifiant(_ s: String) -> Bool {
    let m = s.split(separator: ".", omittingEmptySubsequences: false)
    guard m.count >= 3, let tete = m.first, ["com", "org", "net", "io", "fr", "co", "app", "dev", "me", "ca", "de", "uk", "us", "ai", "cc", "tv"].contains(tete.lowercased()) else { return false }
    return m.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }
  }
}

func estUnDossier(_ chemin: String) -> Bool {
  var s = stat()
  return lstat(chemin, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR
}
