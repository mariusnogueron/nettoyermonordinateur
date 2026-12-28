/// Le dernier mot avant toute suppression. Une règle peut se tromper de chemin ; la garde, elle, ne connaît que quelques endroits où
/// l'on efface pour de bon, et des endroits où l'on ne touche à rien, quoi qu'on lui demande.
import Darwin
import Foundation

/// Ce qu'on fait d'un élément choisi.
public enum Sort: String, Sendable, Codable {
  /// Supprimé tout de suite : ce sont des fichiers que les programmes refont.
  case efface
  /// Mis à la corbeille : la place revient quand on la vide.
  case corbeille
}

public struct Garde: Sendable {
  let lieux: Lieux
  /// On efface pour de bon seulement à l'intérieur de ces dossiers, jamais les dossiers eux-mêmes.
  private let effacables: [String]
  /// On n'y touche pas, ni à ce qui les contient.
  private let intouchables: [String]

  public init(_ lieux: Lieux) {
    self.lieux = lieux
    effacables =
      [
        "Library/Caches", "Library/Logs", "Library/Unity/cache", "Library/pnpm/store", "Library/Developer/Xcode/DerivedData",
        "Library/Application Support/Adobe/Common", "Library/Application Support/Google/GoogleUpdater/crx_cache", ".npm", ".cache", ".bun/install/cache", ".Trash", ".local/share/claude/versions",
      ].map(lieux.chezMoi) + [lieux.temporaires, lieux.caches, lieux.clones, lieux.tmp]
      + lieux.applications.prefix(1).map { $0 + "/Unity/Hub/Editor" }
    intouchables =
      [
        ".ssh", ".gnupg", ".config", ".claude", ".codex", ".docker/config.json", "Library/Keychains", "Library/Mail", "Library/Messages",
        "Library/Mobile Documents", "Library/Preferences", "Library/Calendars", "Library/Safari", "Library/Accounts", "Library/Syncthing",
        "Library/Application Support/com.apple.TCC", "Library/Application Support/AddressBook", "Library/Application Support/Syncthing",
        "Library/Application Support/CloudDocs", "Library/Application Support/Bitwarden", "Library/Application Support/Ledger Live",
        "Library/Caches/com.apple.mediaanalysisd", "Library/Caches/CloudKit",
      ].map(lieux.chezMoi)
  }

  /// Les refus qui disent où aller à la place.
  static let conseils = ["Les photos se suppriment dans Photos.", "Ce jeu se désinstalle depuis Steam."]

  /// Pourquoi on ne supprime pas ce chemin ; rien si c'est permis.
  public func refus(_ chemin: String, _ sort: Sort) -> String? {
    let morceaux = chemin.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
    guard chemin.hasPrefix("/"), !morceaux.isEmpty, !morceaux.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
      return "Le chemin n’est pas clair."
    }
    // Un lien dans le chemin mènerait la suppression ailleurs que là où on croit être.
    let dessus = (chemin as NSString).deletingLastPathComponent
    guard vraiChemin(dessus) == dessus else { return "Le chemin passe par un lien." }

    var s = stat(), haut = stat()
    guard lstat(chemin, &s) == 0, lstat(dessus, &haut) == 0 else { return "Il n’existe plus." }
    guard s.st_dev == haut.st_dev else { return "C’est un autre disque." }

    if intouchables.contains(where: { chemin == $0 || chemin.hasPrefix($0 + "/") || $0.hasPrefix(chemin + "/") }) {
      return "Ce dossier est protégé."
    }
    switch sort {
    case .efface:
      guard s.st_uid == geteuid() else { return "Il appartient au système." }
      if effacables.contains(where: { chemin.hasPrefix($0 + "/") }) { return nil }
      if estCacheDApp(chemin) { return nil }
      return "On n’efface rien à cet endroit."
    case .corbeille:
      return refusCorbeille(chemin)
    }
  }

  /// Les caches rangés à côté des données d'une app : seulement ceux dont le nom dit qu'ils se refont.
  private func estCacheDApp(_ chemin: String) -> Bool {
    let support = lieux.chezMoi("Library/Application Support/"), conteneurs = lieux.chezMoi("Library/Containers/")
    if chemin.hasPrefix(support) {
      let m = chemin.dropFirst(support.count).split(separator: "/").map(String.init)
      guard m.count >= 2, m[0] != "Adobe", let nom = m.last else { return false }
      return CachesChromium.noms.contains(nom) || (nom == "CacheStorage" && m[m.count - 2] == "Service Worker")
    }
    if chemin.hasPrefix(conteneurs) {
      let m = chemin.dropFirst(conteneurs.count).split(separator: "/").map(String.init)
      return m.count >= 5 && !m[0].hasPrefix("com.apple.") && m[1...3] == ["Data", "Library", "Caches"]
    }
    return false
  }

  /// La corbeille se rattrape : on y met les fichiers de l'utilisateur, mais ni ses dossiers de base, ni ce qui tient le Mac debout.
  private func refusCorbeille(_ chemin: String) -> String? {
    let application = lieux.applications.contains { chemin.hasPrefix($0 + "/") }
    guard chemin.hasPrefix(lieux.maison + "/") || application else { return "Il appartient au système." }
    let base = [
      "Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public", "Applications", "Library/Application Support",
      "Library/Containers", "Library/Group Containers", "Library/Caches", "Library/Logs", "Library/Developer",
    ].map(lieux.chezMoi)
    if base.contains(chemin) { return "C’est un dossier de base de ton Mac." }
    // Syncthing marque d'un « .stfolder » chaque dossier qu'il garde à jour. On regarde aussi un cran plus bas, pour celui qui les réunit.
    let dedans = (chemin as NSString).deletingLastPathComponent == lieux.maison ? (try? FileManager.default.contentsOfDirectory(atPath: chemin)) ?? [] : []
    if ([""] + dedans.map { "/" + $0 }).contains(where: { access(chemin + $0 + "/.stfolder", F_OK) == 0 }) {
      return "Syncthing s’en occupe\u{A0}: arrête d’abord la synchronisation."
    }
    if chemin.contains(".photoslibrary") { return Self.conseils[0] }
    if chemin.contains("/steamapps/") { return Self.conseils[1] }
    if chemin.contains(".app/") { return "C’est un morceau d’app : supprime l’app entière." }
    if chemin.contains("/.git/") || chemin.hasSuffix("/.git") { return "C’est l’historique d’un projet." }
    return nil
  }
}

/// Les dossiers que tout navigateur de la famille de Chrome, et toute app faite avec, refait de lui-même.
/// N'y est pas le `ScriptCache` des Service Workers : sans lui, des extensions cessent de marcher.
enum CachesChromium {
  static let noms: Set<String> = [
    "Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache", "GraphiteDawnCache", "GPUPersistentCache", "DawnCache",
    "GrShaderCache", "ShaderCache", "Cache.noindex", "CachedData",
  ]
}
