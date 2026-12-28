/// L'état de l'app : ce qui a été mesuré, ce qui est choisi, ce qui est en train de se faire.
import AppKit
import Moteur
import SwiftUI

/// Fait un long travail sur un fil à part. Les fils de Swift Concurrency sont comptés : une minute de disque en bloquerait un pour rien.
func enFond<T>(_ travail: @escaping () -> T) async -> T {
  await withCheckedContinuation { suite in
    DispatchQueue.global(qos: .userInitiated).async { suite.resume(returning: travail()) }
  }
}

enum Ecran: String, CaseIterable, Identifiable {
  case nettoyage = "Nettoyage", fichiers = "Gros fichiers", applications = "Applications", carte = "Carte", historique = "Historique"

  var id: Self { self }
  var symbole: String {
    switch self {
    case .nettoyage: "sparkles"
    case .fichiers: "doc"
    case .applications: "square.grid.2x2"
    case .carte: "square.split.2x2"
    case .historique: "clock.arrow.circlepath"
    }
  }
}

/// Demande au Finder de jeter ce que macOS protège : c'est lui qui réclame le mot de passe. À appeler hors du fil principal.
@Sendable func jeterAvecMotDePasse(_ chemin: String) -> String? {
  let fini = DispatchSemaphore(value: 0)
  nonisolated(unsafe) var ou: String?
  DispatchQueue.main.async {
    NSWorkspace.shared.recycle([URL(fileURLWithPath: chemin)]) { partis, _ in
      ou = partis.values.first?.path
      fini.signal()
    }
  }
  fini.wait()
  return ou
}

/// L'accès complet au disque, que macOS ne donne qu'à la main dans les réglages.
enum Acces {
  static func complet() -> Bool {
    // Deux fichiers que seul cet accès ouvre ; le premier n'existe plus dans macOS 27. Les essayer inscrit l'app dans la liste des réglages.
    [NSHomeDirectory(), ""].contains {
      let fd = open($0 + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
      if fd >= 0 { close(fd) }
      return fd >= 0
    }
  }

  static func ouvrirLesReglages() {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!)
  }
}

@MainActor @Observable
final class Atelier {
  enum Etape: Equatable {
    case repos
    case analyse(vus: Int, sur: Int)
    case choix
    case nettoyage(faits: Int, sur: Int)
    case fini
  }

  var ecran = Ecran.nettoyage
  private(set) var disque: Disque
  private(set) var lieux: Lieux
  var acces: Bool { lieux.complet }
  /// Les apps ouvertes parmi celles que montrent les écrans, par chemin.
  private(set) var ouvertes: Set<String> = []

  // Nettoyage
  private(set) var etape = Etape.repos
  private(set) var resultat: Resultat?
  private(set) var choix: Set<Int> = []
  /// Ce que rendrait le choix.
  private(set) var gain: Int64 = 0
  private(set) var dernier: Passage?
  private var retires: Set<Int> = []
  @ObservationIgnored private var analyse: Analyse?
  @ObservationIgnored private var balai: Balai?

  // Le disque entier
  enum Fouille: Equatable { case repos, encours(vus: Int, sur: Int), faite }
  private(set) var fouille = Fouille.repos
  private(set) var mesure: Mesure?
  private(set) var gros: [GrosFichier] = []
  var ici: Noeud?
  /// Change à chaque fois qu'un dossier quitte la carte ou y revient.
  private(set) var retouches = 0
  @ObservationIgnored private var partis: [String: (noeud: Noeud?, gros: GrosFichier?)] = [:]
  @ObservationIgnored private var exploration: Exploration?

  // Applications
  private(set) var apps: [AppMesuree]?
  private(set) var appsLues = 0
  @ObservationIgnored private var inventaire: Inventaire?

  // Historique et annulation
  private(set) var passages: [Passage] = []
  var annonce: Annonce?
  struct Annonce: Identifiable, Equatable {
    let id = UUID()
    let texte: String
    var ligne: Passage.Ligne?
  }

  @ObservationIgnored private let historique: Historique
  @ObservationIgnored private var veilleur: NSObjectProtocol?

  @ObservationIgnored private let verifierLAcces: () -> Bool

  init(_ lieux: Lieux = .duMac, historique: Historique = Historique(), acces: @escaping () -> Bool = Acces.complet) {
    self.lieux = lieux
    self.historique = historique
    verifierLAcces = acces
    disque = Disque.lire(lieux.volume)
    self.lieux.complet = acces()
    passages = historique.lire()
    veilleur = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.revenir() }
    }
  }

  private func revenir() {
    disque = Disque.lire(lieux.volume)
    let avant = acces
    lieux.complet = verifierLAcces()
    // L'accès vient d'être donné : ce qui était caché se mesure maintenant.
    if acces, !avant, etape == .choix { analyser() }
  }

  /// Suit les apps qui s'ouvrent et se ferment, tant que la fenêtre est là.
  func suivreLesApps() async {
    while !Task.isCancelled {
      noterOuvertes(await enFond { Occupation.appsOuvertes() })
      try? await Task.sleep(for: .seconds(2))
    }
  }

  private func noterOuvertes(_ toutes: Set<String>) {
    let montrees = (resultat?.elements ?? []).flatMap(\.apps).map(\.chemin) + (apps ?? []).map(\.app.chemin)
    let maintenant = toutes.intersection(montrees)
    if maintenant == ouvertes { return }
    let bloques = Set(elements.filter(bloque).map(\.id))
    ouvertes = maintenant
    // Fermer une app coche ses caches ; la rouvrir les décoche.
    let changes = elements.filter { bloques.contains($0.id) != bloque($0) }
    guard etape == .choix, !changes.isEmpty else { return }
    choisir(changes.reduce(choix) { bloque($1) ? $0.subtracting($1.choix) : $1.sansRisque ? $0.union($1.choix) : $0 })
  }

  // MARK: Nettoyage

  /// Les lignes à montrer, sans ce qui vient d'être supprimé.
  var elements: [Element] { (resultat?.elements ?? []).filter { !$0.choix.isSubset(of: retires) } }

  func analyser() {
    if case .analyse = etape { return }
    if case .nettoyage = etape { return }
    let a = Analyse(lieux)
    analyse = a
    let sur = UserDefaults.standard.integer(forKey: "derniersFichiers")
    etape = .analyse(vus: 0, sur: sur)
    Task {
      let suivi = suivre { [weak self] in self?.etape = .analyse(vus: a.avancement, sur: sur) }
      let (r, ouvertes) = await enFond { (a.lancer(), Occupation.appsOuvertes()) }
      suivi.cancel()
      guard analyse === a else { return }
      analyse = nil
      UserDefaults.standard.set(a.avancement, forKey: "derniersFichiers")
      recevoir(r, ouvertes)
    }
  }

  private func recevoir(_ r: Resultat, _ toutes: Set<String>) {
    resultat = r
    retires = []
    noterOuvertes(toutes)
    disque = Disque.lire(lieux.volume)
    choisir(r.elements.filter { $0.sansRisque && !bloque($0) }.reduce(into: Set()) { $0.formUnion($1.choix) })
    etape = .choix
  }

  func arreterLAnalyse() {
    analyse?.arreter()
    analyse = nil
    etape = resultat == nil ? .repos : .choix
  }

  /// L'app à fermer avant de toucher à cet élément, s'il y en a une.
  func occupante(_ e: Element) -> Appli? { e.apps.first { ouvertes.contains($0.chemin) } }

  func bloque(_ e: Element) -> Bool { occupante(e) != nil }

  /// Ferme l'app comme le ferait ⌘Q : elle peut demander à enregistrer, ou refuser.
  func fermer(_ app: Appli) {
    for a in NSWorkspace.shared.runningApplications where Occupation.apps(a.executableURL?.path ?? "").contains(app.chemin) { a.terminate() }
  }

  /// Fermer un terminal couperait ce qui y tourne : on ne le propose pas.
  func peutFermer(_ app: Appli) -> Bool {
    !["com.mitchellh.ghostty", "com.cmuxterm.app", "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable"].contains(app.identifiant.lowercased())
  }

  func choisir(_ nouveau: Set<Int>) {
    choix = nouveau.subtracting(retires)
    gain = resultat?.octets(choix) ?? 0
  }

  func etat(_ ids: Set<Int>) -> Coche.Etat {
    let pris = ids.intersection(choix).count
    return pris == 0 ? .rien : pris == ids.subtracting(retires).count ? .tout : .partie
  }

  func basculer(_ ids: Set<Int>) { choisir(etat(ids) == .tout ? choix.subtracting(ids) : choix.union(ids)) }

  /// Ce qui est choisi, par élément.
  var panier: [(element: Element, morceaux: [Morceau])] {
    (resultat?.morceaux(choix) ?? []).map { ($0.0, $0.1) }
  }

  func nettoyer() {
    guard let resultat, etape == .choix || etape == .fini, !choix.isEmpty else { return }
    let lots = panier.map { e, m in
      Lot(titre: e.titre, sort: e.sort, octets: resultat.octets(Set(m.map(\.id))), chemins: m.flatMap(\.chemins), apps: e.apps)
    }
    let faits = choix, sur = panier.reduce(0) { $0 + $1.morceaux.reduce(0) { $0 + $1.fichiers } }
    let b = Balai(lieux)
    balai = b
    etape = .nettoyage(faits: 0, sur: sur)
    Task {
      let suivi = suivre { [weak self] in
        guard let self else { return }
        etape = .nettoyage(faits: b.avancement, sur: sur)
        disque = Disque.lire(lieux.volume)
      }
      let p = await enFond { b.balayer(lots) }
      suivi.cancel()
      balai = nil
      // Ce qui a résisté reste dans la liste.
      let rates = Set(p.echecs.map(\.chemin))
      let partis = resultat.morceaux(faits).flatMap(\.1).filter { m in !m.chemins.contains { c in rates.contains { $0 == c || $0.hasPrefix(c + "/") } } }
      retires.formUnion(partis.filter { m in m.chemins.allSatisfy { !existe($0) } }.map(\.id))
      choisir([])
      oublier(partis.flatMap(\.chemins))
      terminer(p)
      dernier = p
      etape = .fini
    }
  }

  func arreterLeNettoyage() { balai?.arreter() }
  func continuer() { etape = .choix }

  private func terminer(_ p: Passage) {
    disque = Disque.lire(lieux.volume)
    guard !p.lignes.isEmpty else { return }
    historique.noter(p)
    passages = historique.lire()
  }

  // MARK: Jeter des fichiers choisis à la main

  /// Met ces fichiers à la corbeille, et propose d'annuler. `solidaire` : si le premier reste, les autres aussi.
  @discardableResult
  func jeter(_ titre: String, _ chemins: [String], octets: Int64, solidaire: Bool = false) async -> [Echec] {
    let lot = Lot(titre: titre, sort: .corbeille, octets: octets, chemins: chemins, solidaire: solidaire)
    let p = await enFond { [lieux] in Balai(lieux, secours: jeterAvecMotDePasse).balayer([lot]) }
    terminer(p)
    if let ligne = p.lignes.first {
      oublier(Array(ligne.corbeille.keys))
      annonce = Annonce(texte: "À la corbeille\u{A0}: \(titre). La place reviendra quand tu la videras.", ligne: ligne)
    } else if let e = p.echecs.first {
      annonce = Annonce(texte: "\((e.chemin as NSString).lastPathComponent) n’a pas bougé. \(e.raison)")
    }
    return p.echecs
  }

  /// Retire de la carte et de la liste ce qui n'est plus là.
  private func oublier(_ chemins: [String]) {
    let absents = Set(chemins.filter { !existe($0) })
    let racine = mesure?.lots[0].enfants.first
    for c in absents {
      let noeud = racine?.trouver(racine?.chemin == Lieux.duMac.volume ? c : String(c.dropFirst(racine?.chemin.count ?? 0)))
      partis[c] = (noeud, gros.first { $0.chemin == c })
      if let ouvert = ici, let noeud, sequence(first: ouvert, next: \.parent).contains(where: { $0 === noeud }) { ici = noeud.parent }
      noeud?.retirer()
    }
    gros.removeAll { absents.contains($0.chemin) }
    apps?.removeAll { absents.contains($0.app.racine) }
    retouches += 1
  }

  func remettre(_ ligne: Passage.Ligne) {
    let rates = historique.remettre(ligne)
    for c in ligne.corbeille.keys where existe(c) {
      guard let p = partis.removeValue(forKey: c) else { continue }
      p.noeud?.remettre()
      if let g = p.gros { gros.append(g) }
    }
    retouches += 1
    annonce = Annonce(texte: rates.first.map { "\(($0.chemin as NSString).lastPathComponent) n’a pas bougé. \($0.raison)" } ?? "Remis en place\u{A0}: \(ligne.titre).")
    if ecran == .applications { inventorier() }
  }

  // MARK: Le disque entier

  func fouiller() {
    if case .encours = fouille { return }
    let e = Exploration(lieux)
    exploration = e
    let sur = e.elements
    fouille = .encours(vus: 0, sur: sur)
    Task {
      let suivi = suivre { [weak self] in self?.fouille = .encours(vus: e.avancement, sur: sur) }
      let (m, g) = await enFond { [lieux] in
        let m = e.lancer()
        return (m, m.lots[0].enfants.first.map { Exploration.grosFichiers($0, lieux) } ?? [])
      }
      suivi.cancel()
      guard exploration === e else { return }
      recevoir(m, g)
    }
  }

  private func recevoir(_ m: Mesure, _ g: [GrosFichier]) {
    exploration = nil
    partis = [:]
    mesure = m
    ici = m.lots[0].enfants.first
    gros = g
    disque = Disque.lire(lieux.volume)
    fouille = .faite
  }

  func arreterLaFouille() {
    exploration?.arreter()
    exploration = nil
    fouille = mesure == nil ? .repos : .faite
  }

  // MARK: Applications

  func inventorier() {
    let i = Inventaire()
    inventaire = i
    Task {
      let suivi = suivre { [weak self] in self?.appsLues = i.avancement }
      let (a, ouvertes) = await enFond { [lieux] in (i.lancer(lieux), Occupation.appsOuvertes()) }
      suivi.cancel()
      guard inventaire === i else { return }
      apps = a
      noterOuvertes(ouvertes)
    }
  }

  /// Rappelle `rappel` dix fois par seconde, jusqu'à ce qu'on l'arrête.
  private func suivre(_ rappel: @escaping @MainActor () -> Void) -> Task<Void, Never> {
    Task { @MainActor in
      while !Task.isCancelled {
        rappel()
        try? await Task.sleep(for: .milliseconds(100))
        if Task.isCancelled { return }
      }
    }
  }
}
