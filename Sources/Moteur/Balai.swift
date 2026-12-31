/// Supprime ce qui a été choisi. Il ne fait confiance à personne : juste avant, il repasse chaque chemin à la garde et regarde de nouveau
/// qui s'en sert, parce que du temps a passé depuis l'analyse.
import Darwin
import Foundation
import Synchronization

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
  private let equipe = Equipe<Tache>()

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
  public var avancement: Int { equipe.avancement }
  public func arreter() { equipe.arreter() }

  /// Bloque jusqu'à la fin : à appeler hors du fil principal.
  public func balayer(_ lots: [Lot]) -> Passage {
    let occupation = relever()
    let avant = Disque.libre(volume)
    var echecs: [Echec] = []
    var corbeilles = [[String: String]](repeating: [:], count: lots.count)
    var demandes: [Demande] = []

    for (i, lot) in lots.enumerated() {
      if let app = lot.apps.first(where: { occupation.enMarche($0.chemin) }) {
        echecs.append(Echec(chemin: lot.titre, raison: "\(app.nom) est ouvert."))
        continue
      }
      if lot.sort == .efface {
        demandes += lot.chemins.map { Demande($0, lot: i) }
        continue
      }
      for (rang, chemin) in lot.chemins.enumerated() {
        let combien = echecs.count
        switch voie(chemin, lot.sort, occupation) {
        case .libre:
          do { corbeilles[i][chemin] = try jeter(chemin) } catch {
            echecs.append(Echec(chemin: chemin, raison: error.localizedDescription))
          }
        case .disparu: break
        case .fermee(let raison): echecs.append(Echec(chemin: chemin, raison: raison))
        }
        if lot.solidaire, rang == 0, echecs.count > combien { break }
      }
    }

    equipe.visiter(demandes.map(Tache.demande), fils: 4, etat: { [Echec]() }) { tache, rates, _, suite in
      self.effacer(tache, occupation, &rates, &suite)
    } rendre: {
      echecs += $0
    }
    var effaces = [[String]](repeating: [], count: lots.count)
    for d in demandes {
      switch d.etat {
      case .partie: effaces[d.lot].append(d.chemin)
      case .entamee: echecs.append(Echec(chemin: d.chemin, raison: "Arrêté."))
      case .attend, .reste: break
      }
    }

    let lignes = lots.enumerated().compactMap { i, lot -> Passage.Ligne? in
      let partis = lot.sort == .efface ? effaces[i].sorted() : corbeilles[i].keys.sorted()
      guard !partis.isEmpty else { return nil }
      return Passage.Ligne(
        titre: lot.titre, sort: lot.sort, octets: lot.octets, chemins: Array(partis.prefix(200)), combien: partis.count, corbeille: corbeilles[i])
    }
    let attendu = lots.reduce(0) { $1.sort == .efface ? $0 + $1.octets : $0 }
    return Passage(id: UUID(), date: Date(), rendu: demandes.isEmpty ? 0 : max(0, attendreLaPlace(avant, attendu) - avant), lignes: lignes, echecs: echecs)
  }

  private enum Voie { case libre, disparu, fermee(String) }

  /// Ce que la garde et les programmes disent de ce chemin, demandé juste avant d'y toucher.
  private func voie(_ chemin: String, _ sort: Sort, _ occupation: Occupation) -> Voie {
    // Déjà disparu : c'est ce qu'on voulait.
    if let refus = garde.refus(chemin, sort) { return access(chemin, F_OK) == 0 ? .fermee(refus) : .disparu }
    return occupation.occupant(chemin).map { .fermee("\($0.programme) s’en sert.") } ?? .libre
  }

  /// D'ordinaire, la place est revenue dès la suppression. Si le compte n'y est pas, on attend que le chiffre se pose, 8 secondes au plus.
  private func attendreLaPlace(_ avant: Int64, _ attendu: Int64) -> Int64 {
    var libre = Disque.libre(volume), calme = 0
    for _ in 0..<32 where calme < 4 && libre - avant < attendu {
      usleep(250_000)
      let maintenant = Disque.libre(volume)
      calme = abs(maintenant - libre) < 20_000_000 ? calme + 1 : 0
      libre = maintenant
    }
    return libre
  }

  // MARK: Effacer

  /// Un chemin choisi, et ce qu'il est devenu.
  private final class Demande {
    enum Etat { case attend, entamee, partie, reste }
    let chemin: String, lot: Int
    var etat = Etat.attend
    init(_ chemin: String, lot: Int) { (self.chemin, self.lot) = (chemin, lot) }
  }

  /// Le travail se partage par dossier : un seul gros cache va ainsi aussi vite que mille petits.
  private enum Tache {
    case demande(Demande)
    /// Un élément d'un dossier, qui en est peut-être un lui-même.
    case element(String, dans: Dossier)
    /// Des fichiers d'un même dossier, quand il en a trop pour un seul fil.
    case fichiers(ArraySlice<String>, dans: Dossier)
  }

  /// Un dossier tenu ouvert tant qu'il reste quelque chose à en retirer : même si quelqu'un pose un lien en chemin, on ne sort pas de là où
  /// on est entré.
  private final class Dossier {
    private(set) var fd: Int32
    let nom: String
    let dessus: Dossier?
    let disque: dev_t
    let demande: Demande
    /// Les tâches à finir avant qu'il ne parte à son tour ; la première est de le lire.
    let attendues = Atomic(1)
    let intact = Atomic(true)

    init(_ fd: Int32, _ nom: String, sous dessus: Dossier?, disque: dev_t, _ demande: Demande) {
      self.fd = fd
      self.nom = nom
      self.dessus = dessus
      self.disque = disque
      self.demande = demande
    }

    deinit { fermer() }

    func fermer() {
      if fd >= 0 { close(fd) }
      fd = -1
    }

    var chemin: String { dessus.map { $0.chemin + "/" + nom } ?? nom }

    func rater(_ element: String, _ raison: String, _ rates: inout [Echec]) {
      rates.append(Echec(chemin: chemin + "/" + element, raison: raison))
      intact.store(false, ordering: .relaxed)
    }
  }

  /// Fait une tâche, pose les suivantes, et renvoie le nombre de fichiers retirés.
  private func effacer(_ tache: Tache, _ occupation: Occupation, _ rates: inout [Echec], _ suite: inout [Tache]) -> Int {
    switch tache {
    case .demande(let d):
      d.etat = .reste
      switch voie(d.chemin, .efface, occupation) {
      case .libre: break
      case .disparu: return 0
      case .fermee(let raison):
        rates.append(Echec(chemin: d.chemin, raison: raison))
        return 0
      }
      let dessus = (d.chemin as NSString).deletingLastPathComponent, fd = open(dessus, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
      var s = stat()
      guard fd >= 0, fstat(fd, &s) == 0 else {
        rates.append(Echec(chemin: d.chemin, raison: Self.raison(errno)))
        return 0
      }
      d.etat = .entamee
      return effacer((d.chemin as NSString).lastPathComponent, dans: Dossier(fd, dessus, sous: nil, disque: s.st_dev, d), &rates, &suite)
    case .element(let nom, let dossier): return effacer(nom, dans: dossier, &rates, &suite)
    case .fichiers(let noms, let dossier):
      defer { finir(dossier, &rates) }
      return retirer(noms, dans: dossier, &rates)
    }
  }

  private func effacer(_ nom: String, dans dessus: Dossier, _ rates: inout [Echec], _ suite: inout [Tache]) -> Int {
    var s = stat()
    guard fstatat(dessus.fd, nom, &s, AT_SYMLINK_NOFOLLOW) == 0 else {
      if errno != ENOENT { dessus.rater(nom, Self.raison(errno), &rates) }
      finir(dessus, &rates)
      return 0
    }
    guard s.st_dev == dessus.disque else {
      dessus.rater(nom, "C’est un autre disque.", &rates)
      finir(dessus, &rates)
      return 0
    }
    guard s.st_mode & S_IFMT == S_IFDIR else {
      defer { finir(dessus, &rates) }
      return retirer([nom], dans: dessus, &rates)
    }

    var fd = openat(dessus.fd, nom, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    if fd < 0, errno == EACCES, fchmodat(dessus.fd, nom, 0o700, AT_SYMLINK_NOFOLLOW) == 0 {
      fd = openat(dessus.fd, nom, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    }
    guard fd >= 0 else {
      dessus.rater(nom, Self.raison(errno, nom, dans: dessus.fd), &rates)
      finir(dessus, &rates)
      return 0
    }
    // La tâche reçue de `dessus` se finira avec ce dossier.
    let ici = Dossier(fd, nom, sous: dessus, disque: dessus.disque, dessus.demande)
    var fichiers: [String] = []
    lireNoms(fd) { nom, dossier in
      if dossier { suite.append(.element(nom, dans: ici)) } else { fichiers.append(nom) }
    }
    let paquet = 256
    for debut in stride(from: paquet, to: fichiers.count, by: paquet) { suite.append(.fichiers(fichiers[debut..<min(debut + paquet, fichiers.count)], dans: ici)) }
    ici.attendues.add(suite.count, ordering: .relaxed)
    defer { finir(ici, &rates) }
    return retirer(fichiers.prefix(paquet), dans: ici, &rates)
  }

  /// Une tâche de moins pour ce dossier. À la dernière, il est vide : il part, et c'en est une de moins pour celui du dessus.
  private func finir(_ dossier: Dossier, _ rates: inout [Echec]) {
    var d = dossier
    while d.attendues.subtract(1, ordering: .acquiringAndReleasing).newValue == 0 {
      let intact = d.intact.load(ordering: .relaxed)
      guard let dessus = d.dessus else {
        d.demande.etat = intact ? .partie : .reste
        return
      }
      // Encore ouvert, il ne partirait qu'à moitié : macOS le mettrait de côté jusqu'à ce qu'on le ferme.
      d.fermer()
      // Un enfant a résisté : le dossier n'est pas vide, inutile de le dire une seconde fois.
      if intact {
        let e = retirer(d.nom, dans: dessus.fd, AT_REMOVEDIR)
        if e != 0 { dessus.rater(d.nom, Self.raison(e, d.nom, dans: dessus.fd), &rates) }
      } else {
        dessus.intact.store(false, ordering: .relaxed)
      }
      d = dessus
    }
  }

  private func retirer(_ noms: ArraySlice<String>, dans dossier: Dossier, _ rates: inout [Echec]) -> Int {
    noms.reduce(0) { faits, nom in
      let e = retirer(nom, dans: dossier.fd, 0)
      if e != 0 { dossier.rater(nom, Self.raison(e, nom, dans: dossier.fd), &rates) }
      return e == 0 ? faits + 1 : faits
    }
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
