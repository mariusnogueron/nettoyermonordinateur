/// Mesure des dossiers, vite et juste. Juste : la taille d'un dossier est ce que sa suppression rendrait. Un clone APFS ou un lien dur ne
/// compte donc que si tous ses exemplaires sont dedans, et une seule fois ; ceux qui ont un jumeau ailleurs ne comptent pas.
import Darwin
import Foundation
import Synchronization

/// Un dossier mesuré, ou un gros fichier. Les petits fichiers sont seulement additionnés à leur dossier : un disque en a des millions.
public final class Noeud {
  public let nom: String
  public let estDossier: Bool
  let profondeur: Int32
  let dessus: Noeud?
  /// Du plus lourd au plus léger. Ceux qui pèsent trop peu n'y sont pas : leur place est quand même dans `octets`.
  public fileprivate(set) var enfants: [Noeud] = []
  /// Ce que rendrait sa suppression, tout compris.
  public fileprivate(set) var octets: Int64 = 0
  public fileprivate(set) var fichiers = 0
  /// La modification la plus récente parmi ses fichiers, en secondes depuis 1970 ; 0 s'il est vide.
  public fileprivate(set) var modifie: Int64 = 0
  /// Le dernier mouvement de quoi que ce soit dedans, dossiers compris, en secondes depuis 1970.
  public fileprivate(set) var activite: Int64 = 0
  /// Une prise de communication est dedans : un programme s'en sert peut-être.
  public fileprivate(set) var prise = false
  /// Un document est dedans, ou c'en est un : un travail que personne ne refera.
  public fileprivate(set) var document = false
  /// Les dossiers que macOS n'a pas laissé lire.
  public fileprivate(set) var refuses = 0

  init(_ nom: String, dossier: Bool, sous dessus: Noeud?) {
    self.nom = nom
    estDossier = dossier
    self.dessus = dessus
    profondeur = (dessus?.profondeur ?? -1) + 1
  }

  /// Le premier dossier où il y a un choix à faire : « Users » ne contient que toi, autant entrer chez toi.
  public var utile: Noeud {
    var n = self
    while let e = n.enfants.first, e.estDossier, !e.enfants.isEmpty, e.octets > n.octets / 100 * 97 { n = e }
    return n
  }

  /// Ce qui est à ce chemin, compté depuis ici.
  public func trouver(_ chemin: String) -> Noeud? {
    chemin.split(separator: "/").reduce(Optional(self)) { n, nom in n?.enfants.first { $0.nom == nom } }
  }

  /// Oublie ce dossier, qui vient de partir : ceux du dessus s'allègent d'autant.
  public func retirer() {
    dessus?.enfants.removeAll { $0 === self }
    peser(-1)
  }

  /// Le remet à sa place.
  public func remettre() {
    dessus?.enfants.append(self)
    dessus?.enfants.sort { $0.octets > $1.octets }
    peser(1)
  }

  private func peser(_ sens: Int) {
    var d = dessus
    while let n = d {
      n.octets += Int64(sens) * octets
      n.fichiers += sens * fichiers
      d = n.dessus
    }
  }

  public var date: Date? { modifie > 0 ? Date(timeIntervalSince1970: TimeInterval(modifie)) : nil }
  /// Le dossier du dessus ; rien pour un chemin qu'on a demandé de mesurer.
  public var parent: Noeud? { profondeur > 2 ? dessus : nil }

  /// Un chemin qu'on a demandé de mesurer est gardé entier en guise de nom : les autres s'y ajoutent.
  public var chemin: String {
    guard let parent else { return nom }
    let debut = parent.chemin
    return debut == "/" ? "/" + nom : debut + "/" + nom
  }

  /// Parents et enfants se tiennent : il faut les séparer pour rendre leur mémoire.
  fileprivate func defaire() {
    for e in enfants { e.defaire() }
    enfants = []
  }
}

/// Plusieurs lots de dossiers mesurés ensemble, pour savoir aussi ce que rendent deux lots supprimés à la fois.
public final class Mesure {
  public let lots: [Noeud]
  /// Les octets partagés entre plusieurs lots, et entre eux seulement : ils ne reviennent que si tous ces lots partent.
  let croises: [(lots: Set<Int>, octets: Int64)]

  init(lots: [Noeud], croises: [(lots: Set<Int>, octets: Int64)]) {
    self.lots = lots
    self.croises = croises
  }

  deinit {
    let lots = lots
    DispatchQueue.global(qos: .utility).async { lots.forEach { $0.defaire() } }
  }

  /// Ce que rendrait la suppression de ces lots-là.
  public func octets(_ choisis: Set<Int>) -> Int64 {
    choisis.reduce(0) { $0 + lots[$1].octets } + croises.reduce(0) { $1.lots.isSubset(of: choisis) ? $0 + $1.octets : $0 }
  }
}

public final class Arpenteur {
  /// Les fichiers à partir de cette taille ont leur propre nœud.
  let seuil: Int64
  /// Les dossiers plus légers que ça ne sont pas gardés à part.
  let elagage: Int64
  let fils: Int
  private let equipe = Equipe<Visite>()
  private var depart: [Visite] = []
  private var clones: [Clone] = []
  private var liens: [Lien] = []

  private struct Clone { let numero: UInt64, octets: Int64, exemplaires: UInt32, noeud: Noeud }
  private struct Lien { let attributs: Attributs, prive: Int64, noeud: Noeud }

  /// Un dossier à lire. Sans dossier au-dessus de lui, son nom est tout son chemin.
  private struct Visite { let noeud: Noeud, dessus: Ouvert?, calme: Calme? }

  /// Un dossier tenu ouvert tant qu'il reste des siens à ouvrir : partir de lui évite de redescendre tout le chemin à chaque fois.
  private final class Ouvert {
    let fd: Int32
    init(_ fd: Int32) { self.fd = fd }
    deinit { close(fd) }
  }

  /// Un lot qui ne sert que si rien n'y a bougé depuis une date. Un seul fichier plus récent, ou une prise, et il est perdu : lire la suite
  /// n'y changerait rien.
  private final class Calme {
    private let depuis: Int64
    private let rompu = Atomic(false)
    init(depuis: Int64) { self.depuis = depuis }
    var estRompu: Bool { rompu.load(ordering: .relaxed) }
    func rompre(_ n: Noeud) -> Bool {
      guard n.activite >= depuis || n.prise else { return false }
      rompu.store(true, ordering: .relaxed)
      return true
    }
  }

  /// Ce que chaque fil note de son côté.
  private struct Carnet {
    var clones: [Clone] = []
    var liens: [Lien] = []
    /// Vrai si le dernier dossier qui avait des fichiers avait des clones : ses voisins en ont sans doute aussi.
    var parmiDesClones = false
  }

  public init(seuil: Int64 = .max, elagage: Int64 = 0, fils: Int = 6) {
    self.seuil = seuil
    self.elagage = elagage
    self.fils = fils
  }

  /// Le nombre d'éléments déjà lus, pour la progression.
  public var avancement: Int { equipe.avancement }
  public func arreter() { equipe.arreter() }

  /// Mesure chaque lot de chemins. Bloque jusqu'à la fin : à appeler hors du fil principal.
  ///
  /// `calmes` : pour un lot qui ne sert que s'il est au repos, la date (en secondes depuis 1970) depuis laquelle rien ne doit y avoir bougé.
  /// Un lot qui a bougé depuis n'est pas lu jusqu'au bout : son `activite` ou sa `prise` le disent, et le reste n'est pas à croire.
  public func mesurer(_ lots: [[String]], calmes: [Int64?] = []) -> Mesure {
    let tout = Noeud("", dossier: true, sous: nil)
    let repos = lots.indices.map { i in i < calmes.count ? calmes[i].map { Calme(depuis: $0) } : nil }
    let mesures = zip(lots, repos).map { chemins, calme in
      let lot = Noeud("", dossier: true, sous: tout)
      for chemin in chemins { ajouterRacine(chemin, a: lot, calme) }
      return lot
    }
    equipe.visiter(depart, fils: fils, etat: { Carnet() }) { [seuil] v, carnet, tampon, suite in
      if v.calme?.estRompu ?? false { return 0 }
      let noeud = v.noeud, options = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
      let fd = v.dessus.map { openat($0.fd, noeud.nom, options) } ?? open(noeud.nom, options)
      guard fd >= 0 else {
        noeud.refuses += 1
        return 0
      }
      let ici = Ouvert(fd)
      var lus = 0, fichiers = 0, clones = 0
      let erreur = lireDossier(fd, tampon, carnet.parmiDesClones ? .exemplaires : .tailles) { nom, f in
        lus += 1
        noeud.activite = max(noeud.activite, f.modifie, f.change)
        if f.estPrise { noeud.prise = true }
        if let calme = v.calme, calme.rompre(noeud) { return false }
        if !noeud.document, estUnDocument(nom) { noeud.document = true }
        if f.estDossier {
          if f.estMontage || f.estDansLeNuage { return true }
          let fils = Noeud(String(cString: nom), dossier: true, sous: noeud)
          noeud.enfants.append(fils)
          suite.append(Visite(noeud: fils, dessus: ici, calme: v.calme))
          return true
        }
        var f = f
        fichiers += 1
        if f.partageTout {
          clones += 1
          if f.exemplaires == 0 { f.exemplaires = nombreDExemplaires(fd, nom) ?? 1 }
        }
        var ou = noeud
        if f.alloue >= seuil {
          ou = Noeud(String(cString: nom), dossier: false, sous: noeud)
          noeud.enfants.append(ou)
        }
        Self.ranger(f, f.estClonePartiel ? taillePrivee(fd, nom) ?? f.alloue : f.alloue, dans: ou, &carnet)
        return true
      }
      if fichiers > 0 { carnet.parmiDesClones = clones > 0 }
      if erreur != 0 { noeud.refuses += 1 }
      return lus
    } rendre: { [self] carnet in
      clones += carnet.clones
      liens += carnet.liens
    }

    let croises = attribuerPartages(tout, mesures, perdus: repos.map { $0?.estRompu ?? false })
    mesures.forEach(cumuler)
    return Mesure(lots: mesures, croises: croises)
  }

  private func ajouterRacine(_ chemin: String, a lot: Noeud, _ calme: Calme?) {
    var s = stat()
    guard lstat(chemin, &s) == 0 else { return }
    let dossier = s.st_mode & S_IFMT == S_IFDIR
    let n = Noeud(chemin, dossier: dossier, sous: lot)
    lot.enfants.append(n)
    n.activite = Int64(max(s.st_mtimespec.tv_sec, s.st_ctimespec.tv_sec))
    n.prise = s.st_mode & S_IFMT == S_IFSOCK
    if let calme, calme.rompre(n) { return }
    n.document = estUnDocument((chemin as NSString).lastPathComponent)
    if dossier {
      depart.append(Visite(noeud: n, dessus: nil, calme: calme))
    } else if let f = attributs(chemin) {
      var carnet = Carnet()
      Self.ranger(f, f.estClonePartiel ? taillePrivee(AT_FDCWD, chemin) ?? f.alloue : f.alloue, dans: n, &carnet)
      clones += carnet.clones
      liens += carnet.liens
    }
  }

  /// `prive` : ce que rendrait ce fichier, supprimé seul, s'il n'est ni un clone entier ni un fichier à plusieurs noms.
  private static func ranger(_ f: Attributs, _ prive: Int64, dans n: Noeud, _ carnet: inout Carnet) {
    n.fichiers += 1
    n.modifie = max(n.modifie, f.modifie)
    if f.liens > 1 {
      carnet.liens.append(Lien(attributs: f, prive: prive, noeud: n))
    } else if f.estClone {
      carnet.clones.append(Clone(numero: f.clone, octets: f.alloue, exemplaires: f.exemplaires, noeud: n))
    } else {
      n.octets += prive
    }
  }

  // MARK: Les blocs partagés

  /// Un fichier à plusieurs noms, ou à plusieurs clones, ne rend sa place qu'avec son dernier exemplaire. On la compte donc au dossier
  /// le plus profond qui les contient tous, et nulle part s'il en existe un ailleurs.
  private func attribuerPartages(_ tout: Noeud, _ lots: [Noeud], perdus: [Bool]) -> [(lots: Set<Int>, octets: Int64)] {
    var croises: [Set<Int>: Int64] = [:]
    let rang = Dictionary(uniqueKeysWithValues: lots.enumerated().map { (ObjectIdentifier($1), $0) })
    func lot(_ n: Noeud) -> Int {
      var n = n
      while n.profondeur > 1 { n = n.dessus! }
      return rang[ObjectIdentifier(n)]!
    }
    // D'un lot perdu, on n'a vu qu'une partie, et jamais la même d'une fois sur l'autre : elle ne compte pour personne.
    if perdus.contains(true) {
      clones.removeAll { perdus[lot($0.noeud)] }
      liens.removeAll { perdus[lot($0.noeud)] }
    }
    func rendre(_ octets: Int64, _ exemplaires: [Noeud]) {
      let commun = exemplaires.dropFirst().reduce(exemplaires[0], Self.ancetre)
      if commun === tout { croises[Set(exemplaires.map(lot)), default: 0] += octets } else { commun.octets += octets }
    }

    // Les liens d'abord : tous ses noms réunis, un fichier redevient ordinaire, et peut alors être le clone d'un autre.
    // Des millions d'entrées : on trie sur place et on lit par paquets, sans dictionnaire.
    var entiers = clones.map { ($0, [Noeud]?.none) }
    liens.sort { $0.attributs.inode < $1.attributs.inode }
    Self.paquets(liens, memes: { $0.attributs.inode == $1.attributs.inode }) { noms in
      let f = noms.first!.attributs, noeuds = noms.map(\.noeud)
      guard noms.count == f.liens else { return }
      if f.estClone {
        entiers.append((Clone(numero: f.clone, octets: f.alloue, exemplaires: f.exemplaires, noeud: noeuds[0]), noeuds))
      } else {
        rendre(noms.first!.prive, noeuds)
      }
    }
    entiers.sort { $0.0.numero < $1.0.numero }
    Self.paquets(entiers, memes: { $0.0.numero == $1.0.numero }) { p in
      if p.count == p.first!.0.exemplaires { rendre(p.first!.0.octets, p.flatMap { $0.1 ?? [$0.0.noeud] }) }
    }
    clones = []
    liens = []
    return croises.map { ($0.key, $0.value) }
  }

  /// Donne à `traite` chaque suite d'éléments pareils d'une liste triée.
  private static func paquets<T>(_ liste: [T], memes: (T, T) -> Bool, _ traite: (ArraySlice<T>) -> Void) {
    var debut = 0
    while debut < liste.count {
      var fin = debut + 1
      while fin < liste.count, memes(liste[debut], liste[fin]) { fin += 1 }
      traite(liste[debut..<fin])
      debut = fin
    }
  }

  private static func ancetre(_ a: Noeud, _ b: Noeud) -> Noeud {
    var a = a, b = b
    while a !== b {
      if a.profondeur >= b.profondeur { a = a.dessus! } else { b = b.dessus! }
    }
    return a
  }

  /// Additionne chaque dossier dans celui du dessus, et range les enfants du plus lourd au plus léger.
  private func cumuler(_ n: Noeud) {
    for e in n.enfants {
      cumuler(e)
      n.octets += e.octets
      n.fichiers += e.fichiers
      n.refuses += e.refuses
      n.modifie = max(n.modifie, e.modifie)
      n.activite = max(n.activite, e.activite)
      n.prise = n.prise || e.prise
      n.document = n.document || e.document
    }
    if elagage > 0, n.profondeur > 1 { n.enfants.removeAll { $0.octets < elagage } }
    n.enfants.sort { $0.octets > $1.octets }
  }
}
