/// Supprime ce qui a été choisi. Il ne fait confiance à personne : juste avant, il repasse chaque chemin à la garde et regarde de nouveau
/// qui s'en sert, parce que du temps a passé depuis l'analyse.
import Darwin
import Foundation

public struct Echec: Codable, Hashable, Sendable {
  public let chemin: String
  public let raison: String
}

/// Un nettoyage fait, tel que l'historique le garde.
public struct Passage: Codable, Identifiable, Sendable {
  public struct Ligne: Codable, Hashable, Sendable {
    public let titre: String
    public let sort: Sort
    public let octets: Int64
    /// Les premiers chemins supprimés ; `combien` les compte tous.
    public let chemins: [String]
    public let combien: Int
    /// Où chaque chemin est allé dans la corbeille, pour pouvoir le remettre.
    public let corbeille: [String: String]
  }

  public let id: UUID
  public let date: Date
  /// La place gagnée, mesurée sur le disque avant et après. Rien pour ce qui est allé à la corbeille : la place n'est pas encore revenue.
  public let rendu: Int64
  public let lignes: [Ligne]
  public let echecs: [Echec]

  public var efface: Int64 { lignes.filter { $0.sort == .efface }.reduce(0) { $0 + $1.octets } }
  public var jete: Int64 { lignes.filter { $0.sort == .corbeille }.reduce(0) { $0 + $1.octets } }
}

/// Un lot à supprimer d'un même geste.
public struct Lot: Sendable {
  public let titre: String
  public let sort: Sort
  public let octets: Int64
  public let chemins: [String]
  /// Les apps qui doivent être fermées.
  public let apps: [Appli]
  /// Pour la corbeille : si le premier chemin résiste, les autres ne bougent pas. Une app qui reste garde ses données.
  public let solidaire: Bool

  public init(titre: String, sort: Sort, octets: Int64, chemins: [String], apps: [Appli] = [], solidaire: Bool = false) {
    self.titre = titre
    self.sort = sort
    self.octets = octets
    self.chemins = chemins
    self.apps = apps
    self.solidaire = solidaire
  }
}

public final class Balai: @unchecked Sendable {
  private let garde: Garde
  private let volume: String
  private let relever: @Sendable () -> Occupation
  private let jeter: @Sendable (String) throws -> String
  private let equipe = Equipe<(Int, String)>()
  private let verrou = NSLock()
  private var arrete = false
  private var faits = 0

  /// `secours` met à la corbeille ce que macOS ne laisse partir qu'avec un mot de passe, et dit où c'est allé.
  public convenience init(_ lieux: Lieux = .duMac, secours: @escaping @Sendable (String) -> String? = { _ in nil }) {
    self.init(lieux, relever: { Occupation.relever() }) { try Self.jeter($0, secours) }
  }

  static func jeter(_ chemin: String, _ secours: (String) -> String?) throws -> String {
    var ou: NSURL?
    do {
      try FileManager.default.trashItem(at: URL(fileURLWithPath: chemin), resultingItemURL: &ou)
      return ou?.path ?? ""
    } catch let e as CocoaError where e.code == .fileWriteNoPermission {
      // EPERM : macOS refuse, mot de passe ou non. Sinon c'est à un administrateur, et un mot de passe suffit.
      if access(chemin, W_OK) != 0, errno == EPERM { throw chemin.hasSuffix(".app") ? Refus.app : .verrou }
      guard let ou = secours(chemin) else { throw Refus.motDePasse }
      return ou
    }
  }

  enum Refus: LocalizedError {
    case motDePasse, app, verrou

    var errorDescription: String? {
      switch self {
      case .motDePasse: "Il faut le mot de passe d’un administrateur."
      case .app: "macOS protège les apps\u{A0}: autorise NettoyerMonOrdinateur dans Réglages, sous « Gestion des apps »."
      case .verrou: "Il est verrouillé\u{A0}: déverrouille-le dans le Finder, avec « Lire les informations »."
      }
    }
  }

  init(_ lieux: Lieux, relever: @escaping @Sendable () -> Occupation, jeter: @escaping @Sendable (String) throws -> String) {
    garde = Garde(lieux)
    volume = lieux.volume
    self.relever = relever
    self.jeter = jeter
  }

  /// Le nombre de fichiers déjà supprimés.
  public var avancement: Int { verrou.withLock { faits } }

  public func arreter() {
    verrou.withLock { arrete = true }
    equipe.arreter()
  }

  /// Bloque jusqu'à la fin : à appeler hors du fil principal.
  public func balayer(_ lots: [Lot]) -> Passage {
    let occupation = relever()
    let avant = Disque.lire(volume).libre
    var echecs: [Echec] = []
    var corbeilles = [[String: String]](repeating: [:], count: lots.count)
    var aEffacer: [(Int, String)] = []

    for (i, lot) in lots.enumerated() {
      if let app = lot.apps.first(where: { occupation.enMarche($0.chemin) }) {
        echecs.append(Echec(chemin: lot.titre, raison: "\(app.nom) est ouvert."))
        continue
      }
      for (rang, chemin) in lot.chemins.enumerated() {
        let combien = echecs.count
        if let refus = garde.refus(chemin, lot.sort) {
          // Déjà disparu : c'est ce qu'on voulait.
          if access(chemin, F_OK) == 0 { echecs.append(Echec(chemin: chemin, raison: refus)) }
        } else if let p = occupation.occupant(chemin) {
          echecs.append(Echec(chemin: chemin, raison: "\(p.programme) s’en sert."))
        } else if lot.sort == .efface {
          aEffacer.append((i, chemin))
        } else {
          do { corbeilles[i][chemin] = try jeter(chemin) } catch {
            echecs.append(Echec(chemin: chemin, raison: error.localizedDescription))
          }
        }
        if lot.solidaire, rang == 0, echecs.count > combien { break }
      }
    }

    var effaces = [[String]](repeating: [], count: lots.count)
    equipe.visiter(aEffacer, fils: 4, etat: { ([(Int, String)](), [Echec]()) }) { tache, etat, _, _ in
      var rates: [Echec] = []
      self.effacer(tache.1, &rates)
      if rates.isEmpty { etat.0.append(tache) } else { etat.1 += rates }
      return 1
    } rendre: { etat in
      for (i, chemin) in etat.0 { effaces[i].append(chemin) }
      echecs += etat.1
    }

    let lignes = lots.enumerated().compactMap { i, lot -> Passage.Ligne? in
      let partis = lot.sort == .efface ? effaces[i].sorted() : corbeilles[i].keys.sorted()
      guard !partis.isEmpty else { return nil }
      return Passage.Ligne(
        titre: lot.titre, sort: lot.sort, octets: lot.octets, chemins: Array(partis.prefix(200)), combien: partis.count, corbeille: corbeilles[i])
    }
    return Passage(id: UUID(), date: Date(), rendu: aEffacer.isEmpty ? 0 : max(0, attendreLaPlace(avant) - avant), lignes: lignes, echecs: echecs)
  }

  /// APFS rend la place un peu après la suppression : on attend que le chiffre se pose, 8 secondes au plus.
  private func attendreLaPlace(_ avant: Int64) -> Int64 {
    var libre = Disque.lire(volume).libre, calme = 0
    for _ in 0..<32 where calme < 4 {
      usleep(250_000)
      let maintenant = Disque.lire(volume).libre
      calme = abs(maintenant - libre) < 20_000_000 ? calme + 1 : 0
      libre = maintenant
    }
    return libre
  }

  // MARK: Effacer

  private func effacer(_ chemin: String, _ rates: inout [Echec]) {
    let dessus = open((chemin as NSString).deletingLastPathComponent, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard dessus >= 0 else { return rates.append(Echec(chemin: chemin, raison: Self.raison(errno))) }
    defer { close(dessus) }
    var s = stat()
    guard fstat(dessus, &s) == 0 else { return rates.append(Echec(chemin: chemin, raison: Self.raison(errno))) }
    effacer((chemin as NSString).lastPathComponent, dans: dessus, disque: s.st_dev, chemin, &rates)
  }

  /// Descend dossier par dossier, chacun tenu ouvert : même si quelqu'un pose un lien en chemin, on ne sort pas de là où on est entré.
  private func effacer(_ nom: String, dans dessus: Int32, disque: dev_t, _ chemin: String, _ rates: inout [Echec]) {
    if verrou.withLock({ arrete }) { return rates.append(Echec(chemin: chemin, raison: "Arrêté.")) }
    var s = stat()
    guard fstatat(dessus, nom, &s, AT_SYMLINK_NOFOLLOW) == 0 else {
      if errno != ENOENT { rates.append(Echec(chemin: chemin, raison: Self.raison(errno))) }
      return
    }
    guard s.st_dev == disque else { return rates.append(Echec(chemin: chemin, raison: "C’est un autre disque.")) }

    guard s.st_mode & S_IFMT == S_IFDIR else {
      let e = retirer(nom, dans: dessus, 0)
      if e != 0 { rates.append(Echec(chemin: chemin, raison: Self.raison(e, nom, dans: dessus))) } else { verrou.withLock { faits += 1 } }
      return
    }

    var fd = openat(dessus, nom, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    if fd < 0, errno == EACCES, fchmodat(dessus, nom, 0o700, AT_SYMLINK_NOFOLLOW) == 0 {
      fd = openat(dessus, nom, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    }
    guard fd >= 0 else { return rates.append(Echec(chemin: chemin, raison: Self.raison(errno, nom, dans: dessus))) }
    let combien = rates.count
    for enfant in noms(fd) { effacer(enfant, dans: fd, disque: disque, chemin + "/" + enfant, &rates) }
    close(fd)
    // Un enfant a résisté : le dossier n'est pas vide, inutile de le dire une seconde fois.
    guard rates.count == combien else { return }
    let e = retirer(nom, dans: dessus, AT_REMOVEDIR)
    if e != 0 { rates.append(Echec(chemin: chemin, raison: Self.raison(e, nom, dans: dessus))) }
  }

  /// Retire un nom. Un dossier en lecture seule (les paquets de Go) ou un fichier verrouillé demandent un second essai.
  private func retirer(_ nom: String, dans dessus: Int32, _ drapeau: Int32) -> Int32 {
    if unlinkat(dessus, nom, drapeau) == 0 || errno == ENOENT { return 0 }
    guard errno == EACCES || errno == EPERM else { return errno }
    var s = stat()
    if fstat(dessus, &s) == 0 { fchmod(dessus, s.st_mode | 0o700) }
    if fstatat(dessus, nom, &s, AT_SYMLINK_NOFOLLOW) == 0, s.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND) != 0 {
      let fd = openat(dessus, nom, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
      if fd >= 0 {
        fchflags(fd, 0)
        close(fd)
      }
    }
    return unlinkat(dessus, nom, drapeau) == 0 || errno == ENOENT ? 0 : errno
  }

  private func noms(_ fd: Int32) -> [String] {
    guard let d = fdopendir(dup(fd)) else { return [] }
    defer { closedir(d) }
    var noms: [String] = []
    while let e = readdir(d) {
      let nom = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) } }
      if nom != "." && nom != ".." { noms.append(nom) }
    }
    return noms
  }

  /// Ce qu'un `sudo` a laissé dans un cache est à l'administrateur : l'accès complet au disque n'y changerait rien.
  static func raison(_ e: Int32, _ nom: String, dans dessus: Int32) -> String {
    var s = stat()
    if e == EACCES || e == EPERM, fstatat(dessus, nom, &s, AT_SYMLINK_NOFOLLOW) == 0, s.st_uid != geteuid() {
      return "Il appartient à l’administrateur du Mac, pas à toi."
    }
    return raison(e)
  }

  private static func raison(_ e: Int32) -> String {
    switch e {
    case EACCES, EPERM: "macOS le refuse : il est protégé, ou il manque l’accès complet au disque."
    case ENOTEMPTY: "Un programme y écrit encore."
    case EROFS: "Le disque est en lecture seule."
    default: String(cString: strerror(e))
    }
  }
}

/// Les nettoyages passés, dans un fichier à soi.
public struct Historique: Sendable {
  let fichier: String

  public init(_ fichier: String = NSHomeDirectory() + "/Library/Application Support/NettoyerMonOrdinateur/historique.json") { self.fichier = fichier }

  public func lire() -> [Passage] {
    guard let d = FileManager.default.contents(atPath: fichier) else { return [] }
    return (try? JSONDecoder().decode([Passage].self, from: d)) ?? []
  }

  /// Ajoute un passage en tête. Garde les cent derniers.
  public func noter(_ p: Passage) {
    let dossier = (fichier as NSString).deletingLastPathComponent
    try? FileManager.default.createDirectory(atPath: dossier, withIntermediateDirectories: true)
    try? JSONEncoder().encode(Array(([p] + lire()).prefix(100))).write(to: URL(fileURLWithPath: fichier), options: .atomic)
  }

  /// Remet à leur place les fichiers d'une ligne mis à la corbeille. Renvoie ceux qui n'ont pas pu l'être.
  public func remettre(_ ligne: Passage.Ligne) -> [Echec] {
    ligne.corbeille.sorted { $0.key < $1.key }.compactMap { origine, corbeille in
      if access(origine, F_OK) == 0 { return Echec(chemin: origine, raison: "Un autre fichier a pris sa place.") }
      if access(corbeille, F_OK) != 0 { return Echec(chemin: origine, raison: "Il n’est plus dans la corbeille.") }
      do {
        try FileManager.default.createDirectory(atPath: (origine as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try FileManager.default.moveItem(atPath: corbeille, toPath: origine)
        return nil
      } catch { return Echec(chemin: origine, raison: "macOS demande un mot de passe\u{A0}: sors-le de la corbeille depuis le Finder.") }
    }
  }
}
