/// Le catalogue : ce qui se supprime sur ce Mac, ce que ça change, et à quel point c'est sans risque.
///
/// Ajouter une règle : dire où, dire l'effet avec des mots simples, et ne cocher d'avance que ce qui se refait tout seul. Le chemin doit
/// passer la `Garde` ; un essai le vérifie pour chaque règle.
import Darwin
import Foundation

public enum Genre: String, Sendable, Codable {
  case app, creation, code, modeles, temporaires, journaux, mises, installateurs, versions, corbeille, machine

  public var symbole: String {
    switch self {
    case .app: "square.stack.3d.up"
    case .creation: "paintbrush.pointed"
    case .code: "chevron.left.forwardslash.chevron.right"
    case .modeles: "brain"
    case .temporaires: "clock"
    case .journaux: "text.alignleft"
    case .mises: "arrow.down.circle"
    case .installateurs: "shippingbox"
    case .versions: "square.on.square"
    case .corbeille: "trash"
    case .machine: "server.rack"
    }
  }
}

public struct Regle: Sendable {
  /// Un morceau qu'on peut choisir seul : un chemin, ou plusieurs qui n'ont de sens qu'ensemble.
  public struct Morceau: Sendable {
    public let nom: String
    public let chemins: [String]

    public init(_ nom: String, _ chemins: [String]) {
      self.nom = nom
      self.chemins = chemins
    }
  }

  public let id: String
  public let titre: String
  /// Ce que ça change, en une phrase.
  public let effet: String
  public let genre: Genre
  /// Vrai si tout se refait sans que l'on y perde rien : la règle est alors cochée d'avance.
  public let sansRisque: Bool
  public let sort: Sort
  public let morceaux: [Morceau]
  /// Les apps à fermer d'abord.
  public let apps: [Appli]
  /// Ne prend que ce qui n'a pas bougé depuis tant de jours.
  public let repos: Double
  /// Ne prend pas ce qui contient un document. Blender, par exemple, met ses sauvegardes automatiques dans les fichiers temporaires.
  public let sansDocument: Bool

  init(
    _ id: String, _ titre: String, _ genre: Genre, sansRisque: Bool = true, sort: Sort = .efface, apps: [Appli] = [], repos: Double = 0, sansDocument: Bool = false,
    _ effet: String, _ morceaux: [Morceau]
  ) {
    self.id = id
    self.titre = titre
    self.effet = effet
    self.genre = genre
    self.sansRisque = sansRisque
    self.sort = sort
    self.morceaux = morceaux
    self.apps = apps
    self.repos = repos
    self.sansDocument = sansDocument
  }
}

struct Catalogue {
  let lieux: Lieux
  let apps: Applications
  let occupation: Occupation
  /// Qui cherche les projets Unity : l'analyse suit son avancée, et peut l'arrêter.
  var chercheurs = Equipe<(String, Int)>()

  func regles() -> [Regle] {
    // L'ordre compte : un dossier pris par une règle n'est plus proposé par les suivantes. Mais chacune cherche de son côté, toutes à la fois.
    let ouvertes: [() -> [Regle?]] = [
      { [claude, anciennesVersions] }, creation, developpement, mises, navigateurs, cachesDApps, temporaires, { [journaux] },
    ]
    // Celles-ci regardent dans des dossiers que macOS garde. Unity aussi : un projet qu'on n'a pas pu voir ferait passer sa version pour inutile.
    let gardees: [() -> [Regle?]] = [{ [corbeille] }, { [unity] }], dernieres: [() -> [Regle?]] = [{ [installateurs, archives, docker] }]
    return enParallele(lieux.complet ? gardees + ouvertes + dernieres : ouvertes) { $0() }.joined().compactMap { $0 }
  }

  // MARK: Chercher des chemins

  /// Déplie un motif du dossier personnel : « Library/Caches/*.ShipIt ». Une étoile ne traverse pas les dossiers.
  func chez(_ motif: String) -> [String] { deplier(lieux.maison, motif) }

  func deplier(_ base: String, _ motif: String) -> [String] {
    motif.split(separator: "/").reduce([base]) { bases, morceau in
      let morceau = String(morceau)
      if !morceau.contains("*") {
        return bases.map { $0 + "/" + morceau }.filter { access($0, F_OK) == 0 }
      }
      return bases.flatMap { base in contenu(base).filter { fnmatch(morceau, $0, 0) == 0 }.map { base + "/" + $0 } }
    }
  }

  func contenu(_ dossier: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dossier)) ?? []).sorted() }

  func morceaux(_ motifs: String...) -> [Regle.Morceau] {
    motifs.flatMap(chez).map { Regle.Morceau(($0 as NSString).lastPathComponent, [$0]) }
  }

  private func app(_ identifiant: String) -> Appli? { apps.toutes.first { $0.identifiant.lowercased() == identifiant.lowercased() } }
  private func nommees(_ debuts: String...) -> [Appli] { apps.toutes.filter { a in debuts.contains { a.nom.hasPrefix($0) } } }

  // MARK: Les règles

  private var corbeille: Regle? {
    Regle(
      "corbeille", "Corbeille", .corbeille, sansRisque: false, "Ce que tu as déjà jeté. Une fois vidée, rien ne se récupère.",
      contenu(lieux.chezMoi(".Trash")).filter { $0 != ".DS_Store" }.map { .init($0, [lieux.chezMoi(".Trash/" + $0)]) })
  }

  /// Claude Code range les fichiers de travail de chaque session dans /private/tmp, et ne les reprend pas quand elle finit.
  private var claude: Regle? {
    let base = lieux.tmp + "/claude-\(geteuid())"
    let sessions = deplier(base, "s/*").map { Regle.Morceau("Session " + ($0 as NSString).lastPathComponent, [$0]) }
    let projets = deplier(base, "-*/*").map { chemin in
      let projet = ((chemin as NSString).deletingLastPathComponent as NSString).lastPathComponent
      let maison = lieux.maison.replacingOccurrences(of: "/", with: "-") + "-"
      return Regle.Morceau(projet.replacingOccurrences(of: maison, with: ""), [chemin])
    }
    return Regle(
      "claude-sessions", "Sessions Claude Code terminées", .temporaires, sansRisque: false, repos: 3,
      "Leurs fichiers de travail, sans activité depuis 3 jours. Une vieille session rouverte ne les retrouverait pas ; tes projets n’y sont pas.",
      sessions + projets)
  }

  private var anciennesVersions: Regle? {
    let dossier = lieux.chezMoi(".local/share/claude/versions/bundles")
    let versions = contenu(dossier).sorted { $0.compare($1, options: .numeric) == .orderedDescending }
    return Regle(
      "claude-versions", "Anciennes versions de Claude Code", .versions, "Les deux plus récentes restent.",
      versions.dropFirst(2).map { .init($0.split(separator: "@").first.map(String.init) ?? $0, [dossier + "/" + $0]) })
  }

  /// Une version de Unity pèse 15 Go, et on en garde une par projet commencé un jour.
  private var unity: Regle? {
    guard let base = lieux.applications.first.map({ $0 + "/Unity/Hub/Editor" }) else { return nil }
    let versions = contenu(base).filter { !$0.hasPrefix(".") && estUnDossier(base + "/" + $0) }
    guard versions.count > 1 else { return nil }
    let utiles = versionsUnityDemandees()
    // Sans aucun projet trouvé, on ne sait pas laquelle garder : mieux vaut se taire.
    guard !utiles.isDisjoint(with: versions) else { return nil }
    return Regle(
      "unity-versions", "Versions de Unity sans projet", .versions, sansRisque: false,
      "Aucun projet de ton dossier personnel ne les demande. Unity Hub peut les réinstaller.",
      versions.filter { !utiles.contains($0) }.map { .init("Unity " + $0, [base + "/" + $0]) })
  }

  /// Les versions de Unity que demandent les projets trouvés, et ceux que Unity Hub connaît.
  func versionsUnityDemandees() -> Set<String> {
    var versions = Set(
      projetsUnity(lieux.maison, avec: chercheurs).compactMap { projet -> String? in
        let fiche = try? String(contentsOfFile: projet + "/ProjectSettings/ProjectVersion.txt", encoding: .utf8)
        let ligne = fiche?.split(whereSeparator: \.isNewline).first { $0.hasPrefix("m_EditorVersion:") }
        return ligne?.dropFirst("m_EditorVersion:".count).trimmingCharacters(in: .whitespaces)
      })
    if let d = FileManager.default.contents(atPath: lieux.chezMoi("Library/Application Support/UnityHub/projects-v1.json")),
      let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let projets = j["data"] as? [String: [String: Any]]
    {
      versions.formUnion(projets.values.compactMap { $0["version"] as? String })
    }
    return versions
  }

  private func creation() -> [Regle] {
    let effets = "Aperçus déjà calculés. After Effects les refait quand tu relis une composition."
    return [
      Regle("after-effects", "Cache d’After Effects", .creation, apps: nommees("Adobe After Effects"), effets, morceaux("Library/Caches/Adobe/After Effects/*")),
      Regle(
        "adobe-media", "Cache média d’Adobe", .creation, apps: nommees("Adobe After Effects", "Adobe Premiere", "Adobe Media Encoder"),
        "Premiere et After Effects refont ces fichiers à l’ouverture d’un projet.",
        morceaux(
          "Library/Application Support/Adobe/Common/Media Cache Files", "Library/Application Support/Adobe/Common/Media Cache",
          "Library/Application Support/Adobe/Common/Peak Files", "Library/Application Support/Adobe/Common/Analyzer Cache Files")),
      Regle(
        "adobe-caches", "Autres caches d’Adobe", .creation, sansDocument: true, "Aperçus, polices et pages d’accueil des apps Adobe. Elles les refont.",
        morceaux("Library/Caches/Adobe/*", "Library/Caches/Adobe Camera Raw 2", "Library/Caches/com.adobe.*")
          + deplier(lieux.caches, "com.adobe.*").map { .init(($0 as NSString).lastPathComponent, [$0]) }),
      Regle(
        "blender", "Cache de Blender", .creation, apps: nommees("Blender"),
        "Calculs de la carte graphique gardés d’avance. Le premier affichage d’une scène sera plus lent.",
        (deplier(lieux.caches, "org.blenderfoundation.blender") + chez(".cache/cycles") + chez("Library/Caches/Blender")).map {
          .init(($0 as NSString).lastPathComponent, [$0])
        }),
      Regle(
        "unity-cache", "Cache de Unity", .creation,
        apps: lieux.applications.prefix(1).flatMap { deplier($0, "Unity/Hub/Editor/*/Unity.app") }.map {
          Appli(identifiant: "com.unity3d.UnityEditor5.x", nom: "Unity", chemin: $0)
        },
        "Paquets déjà téléchargés. Unity les reprend sur internet à l’ouverture d’un projet.",
        morceaux("Library/Unity/cache/*", "Library/Caches/com.unity3d.*", "Library/Caches/Unity", "Library/Caches/UnityHub")),
    ]
  }

  private func developpement() -> [Regle] {
    let retelecharge = "Paquets déjà téléchargés. Tes projets gardent les leurs."
    return [
      Regle("npm", "Cache de npm", .code, retelecharge, morceaux(".npm/_cacache", ".npm/_npx/*", ".npm/_prebuilds", ".npm/_logs")),
      Regle(
        "uv", "Cache de uv", .code, "Paquets Python déjà téléchargés. Tes projets gardent les leurs.",
        morceaux(".cache/uv/archive-v*/*", ".cache/uv/environments-v*/*", ".cache/uv/wheels-v*", ".cache/uv/sdists-v*", ".cache/uv/builds-v*", ".cache/uv/simple-v*", ".cache/uv/git-v*")),
      Regle(
        "pnpm", "Cache de pnpm", .code, retelecharge,
        morceaux("Library/pnpm/store/v*/files", "Library/pnpm/store/v*/index", "Library/pnpm/store/v*/index.db*", "Library/pnpm/store/v*/tmp", "Library/Caches/pnpm")),
      // Pas JetBrains : son dossier de cache garde aussi l'historique local des fichiers, qui ne se refait pas.
      Regle(
        "paquets", "Caches d’autres outils de code", .code, retelecharge,
        morceaux(
          "Library/Caches/pip", ".bun/install/cache", "Library/Caches/bun", "Library/Caches/Homebrew", "Library/Caches/Yarn", "Library/Caches/node-gyp",
          "Library/Caches/go-build", "Library/Caches/CocoaPods", "Library/Caches/deno", "Library/Caches/typescript", ".cache/node", ".cache/yarn",
          "Library/Caches/com.apple.python", "Library/Caches/ruff", ".cache/pre-commit", "Library/Caches/electron")
          + deplier(lieux.caches, "clang").map { .init("clang", [$0]) }),
      Regle("xcode", "Constructions de Xcode", .code, "Xcode les refait à la prochaine construction.", morceaux("Library/Developer/Xcode/DerivedData/*")),
      Regle(
        "navigateurs-essai", "Navigateurs d’essai", .code, sansRisque: false,
        "Les Chromium et WebKit de Playwright et Puppeteer. Tes essais automatiques devront les retélécharger.",
        morceaux("Library/Caches/ms-playwright/*-*", ".cache/puppeteer/*/*")),
      modeles,
    ].compactMap { $0 }
  }

  /// Chaque modèle garde des liens vers des fichiers rangés ailleurs, parfois communs à deux modèles : ceux-là restent.
  private var modeles: Regle? {
    let hub = lieux.chezMoi(".cache/huggingface/hub")
    let dossiers = chez(".cache/huggingface/hub/models--*") + chez(".cache/huggingface/hub/datasets--*")
    let fichiers = dossiers.map { d in
      contenu(d + "/blobs").compactMap { b -> String? in
        let lien = d + "/blobs/" + b
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: lien)) != nil, let vrai = vraiChemin(lien) else { return nil }
        return vrai.hasPrefix(hub + "/blobs/") ? vrai : nil
      }
    }
    let combien = Dictionary(fichiers.flatMap { Set($0) }.map { ($0, 1) }, uniquingKeysWith: +)
    return Regle(
      "modeles", "Modèles d’IA téléchargés", .modeles, sansRisque: false,
      "Les outils qui s’en servent les retéléchargeront, plusieurs Go à la fois. Garde ceux de tes projets en cours.",
      zip(dossiers, fichiers).map { d, f in
        let nom = (d as NSString).lastPathComponent.components(separatedBy: "--").dropFirst().joined(separator: "/")
        return .init(nom, [d] + Set(f).filter { combien[$0] == 1 }.sorted())
      })
  }

  private func mises() -> [Regle] {
    [
      Regle(
        "mises-a-jour", "Mises à jour déjà installées", .mises, "Les fichiers d’installation que des apps ont laissés derrière elles.",
        morceaux(
          "Library/Caches/*.ShipIt", "Library/Caches/*-updater", "Library/Application Support/Caches/*-updater",
          "Library/Application Support/Google/GoogleUpdater/crx_cache/*"))
    ]
  }

  private func navigateurs() -> [Regle] {
    // Chrome se clone à chaque démarrage pour vérifier sa signature, et oublie son clone quand on le tue au lieu de le fermer.
    deplier(lieux.clones, "*.code_sign_clone").compactMap { dossier in
      let identifiant = String((dossier as NSString).lastPathComponent.dropLast(".code_sign_clone".count))
      let app = app(identifiant)
      let depart = app.flatMap { occupation.depart($0.chemin) } ?? .distantFuture
      let vieux = contenu(dossier).filter { nom in
        var s = stat()
        // Une heure de marge : le clone d'un programme en marche naît juste après son départ.
        return lstat(dossier + "/" + nom, &s) == 0 && Date(timeIntervalSince1970: TimeInterval(s.st_birthtimespec.tv_sec)) < depart.addingTimeInterval(-3600)
      }
      return Regle(
        "clones-" + identifiant, "Copies oubliées de \(app?.nom ?? identifiant)", .temporaires,
        "Il en fait une à chaque démarrage, et l’oublie s’il est coupé net.",
        // Elles se partagent leurs blocs : une seule ne rendrait rien.
        vieux.isEmpty ? [] : [.init("\(vieux.count.enFrancais) copies", vieux.map { dossier + "/" + $0 })])
    }
  }

  /// Une règle par app : tous ses caches ensemble, où qu'ils soient.
  private func cachesDApps() -> [Regle] {
    var parApp: [String: (app: Appli?, nom: String, chemins: [String])] = [:]
    func ajouter(_ dossier: String, _ chemin: String) {
      guard let (cle, app) = aQui(dossier) else { return }
      parApp[cle, default: (app, app?.nom ?? dossier, [])].chemins.append(chemin)
    }
    for nom in contenu(lieux.chezMoi("Library/Caches")) { ajouter(nom, lieux.chezMoi("Library/Caches/" + nom)) }
    for nom in contenu(lieux.caches) { ajouter(nom, lieux.caches + "/" + nom) }
    for chemin in lieux.complet ? chez("Library/Containers/*/Data/Library/Caches/*") : [] {
      ajouter(String(chemin.dropFirst(lieux.chezMoi("Library/Containers/").count).split(separator: "/")[0]), chemin)
    }
    for (dossier, chemin) in cachesChromium() { ajouter(dossier, chemin) }

    return parApp.map { cle, v in
      Regle(
        "cache-" + cle, "Cache de \(v.nom)", .app, apps: v.app.map { [$0] } ?? [], sansDocument: true,
        Self.navigateurs.contains(v.nom.lowercased())
          ? "Les pages mettront un peu plus de temps la première fois. Mots de passe, onglets et historique restent." : "Se refait à mesure que tu t’en sers.",
        v.chemins.map { .init($0.replacingOccurrences(of: lieux.maison, with: "~"), [$0]) })
    }.sorted { $0.id < $1.id }
  }

  private static let navigateurs: Set<String> = ["google chrome", "dia", "arc", "brave browser", "microsoft edge", "firefox", "opera", "vivaldi", "chromium"]

  /// À quelle app est ce dossier de cache. Rien si on ne le sait pas : un dossier inconnu peut servir à autre chose qu'à un cache.
  private func aQui(_ dossier: String) -> (String, Appli?)? {
    let bas = dossier.lowercased()
    if bas.hasPrefix("com.apple.") || bas.hasPrefix("com.crowdstrike.") || bas.hasPrefix("com.sentinelone.") { return nil }
    if let nom = Self.surnoms[bas], let a = apps.toutes.first(where: { $0.nom.lowercased() == nom }) { return (a.identifiant, a) }
    if let a = apps.proprietaire(dossier) { return (a.identifiant, a) }
    return Applications.ressembleAUnIdentifiant(dossier) ? (dossier, nil) : nil
  }

  /// Des dossiers qui ne portent ni le nom ni l'identifiant de leur app.
  private static let surnoms = [
    "google": "google chrome", "google/chrome": "google chrome", "code": "visual studio code", "com.microsoft.vscode": "visual studio code",
    "com.ugreen.desktop": "ugreen nas", "brave software": "brave browser", "company.thebrowser.dia": "dia", "company.thebrowser.browser": "arc",
  ]

  private func cachesChromium() -> [(String, String)] {
    let support = lieux.chezMoi("Library/Application Support")
    func dans(_ profil: String) -> [String] {
      contenu(profil).filter(CachesChromium.noms.contains).map { profil + "/" + $0 } + deplier(profil, "Service Worker/CacheStorage")
    }
    return enParallele(contenu(support).filter { $0 != "Adobe" }) { nom in
      var trouves = dans(support + "/" + nom).map { (nom, $0) }
      // Les navigateurs rangent un dossier par profil.
      for sous in ["User Data", "Chrome"] where estUnDossier(support + "/" + nom + "/" + sous) {
        let donnees = support + "/" + nom + "/" + sous
        for profil in [donnees] + deplier(donnees, "Default") + deplier(donnees, "Profile *") {
          trouves += dans(profil).map { (sous == "Chrome" ? nom + "/" + sous : nom, $0) }
        }
      }
      return trouves
    }.flatMap { $0 }
  }

  private func temporaires() -> [Regle] {
    /// Ceux de macOS et des connexions en cours : il s'en occupe.
    func libre(_ nom: String) -> Bool {
      !nom.hasPrefix("com.apple.") && !nom.hasPrefix("claude-") && !["TemporaryItems", ".DS_Store", "powerlog"].contains(nom) && !nom.hasPrefix("ssh-")
        && !nom.hasPrefix("tmux-")
    }
    let tous = [lieux.temporaires, lieux.tmp].flatMap { base in contenu(base).filter(libre).map { Regle.Morceau($0, [base + "/" + $0]) } }
    return [
      Regle(
        "temporaires", "Fichiers temporaires oubliés", .temporaires, repos: 3, sansDocument: true,
        "Laissés par des programmes déjà fermés, sans activité depuis 3 jours.", tous),
      Regle(
        "temporaires-recents", "Autres fichiers temporaires", .temporaires, sansRisque: false, repos: 1,
        "Moins de 3 jours, ou un document dedans, comme les sauvegardes automatiques de Blender : regarde leurs noms.", tous),
    ]
  }

  private var journaux: Regle? {
    let racine = lieux.chezMoi("Library/Logs")
    let fichiers = (FileManager.default.enumerator(atPath: racine)?.allObjects as? [String] ?? []).map { racine + "/" + $0 }
    return Regle(
      "journaux", "Vieux journaux", .journaux, repos: 7, "Ce que des programmes ont noté de leur activité il y a plus de 7 jours.",
      fichiers.filter { !estUnDossier($0) }.map { .init(String($0.dropFirst(racine.count + 1)), [$0]) })
  }

  private var installateurs: Regle? {
    Regle(
      "installateurs", "Installateurs téléchargés", .installateurs, sansRisque: false, sort: .corbeille, repos: 1,
      "Des .dmg et .pkg : une fois l’app installée, ils ne servent plus.",
      ["dmg", "pkg", "xip", "iso", "mpkg"].flatMap { morceaux("Downloads/*." + $0, "Desktop/*." + $0) })
  }

  private var archives: Regle? {
    let zips = chez("Downloads/*.zip").filter { estUnDossier(String($0.dropLast(4))) }
    return Regle(
      "archives", "Archives déjà ouvertes", .installateurs, sansRisque: false, sort: .corbeille, repos: 1,
      "Le dossier du même nom est juste à côté dans Téléchargements.", zips.map { .init(($0 as NSString).lastPathComponent, [$0]) })
  }

  /// Le disque virtuel de Docker ne rend rien de lui-même, et tout y est : images, conteneurs et données.
  private var docker: Regle? {
    Regle(
      "docker", "Disque virtuel de Docker", .machine, sansRisque: false, sort: .corbeille, apps: app("com.docker.docker").map { [$0] } ?? [], repos: 14,
      "Toutes les images, tous les conteneurs et leurs données sur ce Mac. Docker repartira à vide.",
      morceaux("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"))
  }
}
