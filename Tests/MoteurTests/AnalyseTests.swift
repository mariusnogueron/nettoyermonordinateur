import Darwin
import Foundation
import Testing

@testable import Moteur

@Suite struct AnalyseTests {
  let mac = FauxMac()

  private func remplir() {
    mac.fichier("Library/Caches/com.hnc.Discord/images")
    mac.fichier("Library/Application Support/discord/Cache/data_1")
    mac.fichier("Library/Application Support/discord/Local Storage/comptes")
    mac.fichier("Library/Caches/Adobe/After Effects/27.0/apercus", ko: 256)
    mac.fichier("Library/Caches/com.apple.Music/tout")
    mac.fichier("Library/Caches/inconnu-au-bataillon/tout")
    mac.fichier("Library/Caches/Slack.ShipIt/update")
    mac.fichier(".npm/_cacache/content/a")
    mac.fichier(".cache/uv/archive-v0/abc/lib")
    mac.fichier("Downloads/App.dmg")
    mac.fichier("Downloads/projet.zip")
    mac.fichier("Downloads/projet/lisez-moi")
    mac.fichier("Downloads/photos.zip")
    mac.fichier("Documents/memoire.pages")
    mac.fichier(".Trash/vieux")
    mac.fichier(mac.lieux.temporaires + "/oublie/a")
    mac.fichier(mac.lieux.temporaires + "/com.apple.trucs/a")
    mac.fichier(mac.lieux.tmp + "/claude-\(geteuid())/s/123/scratchpad/rendu.mp4")
    _ = mac.app("Discord", "com.hnc.Discord")
  }

  private func chemins(_ r: Resultat) -> Set<String> {
    Set(r.elements.flatMap { $0.morceaux.flatMap(\.chemins) }.map { $0.replacingOccurrences(of: mac.lieux.maison + "/", with: "") })
  }

  @Test func reunitLesPetitsCachesMaisGardeUnSeul() {
    func titres() -> [String] {
      let regles = Catalogue(lieux: mac.lieux, apps: Applications.installees(mac.lieux.applications), occupation: Occupation(prises: [])).regles()
      return Analyse(mac.lieux, minimum: 1, petit: .max, fils: 2).lancer(regles, Occupation(prises: [])).elements.map(\.titre)
    }
    _ = mac.app("Notion", "notion.id")
    mac.fichier("Library/Application Support/Notion/Cache/a")
    #expect(titres() == ["Cache de Notion"])
    _ = mac.app("Figma", "com.figma.Desktop")
    mac.fichier("Library/Application Support/Figma/Cache/a")
    #expect(titres() == ["Petits caches de 2 apps"])
  }

  @Test func trouveLesCachesEtRienDAutre() {
    remplir()
    let r = mac.analyser(dans: 10)
    let c = chemins(r)
    for attendu in [
      "Library/Caches/com.hnc.Discord", "Library/Application Support/discord/Cache", "Library/Caches/Adobe/After Effects/27.0", "Library/Caches/Slack.ShipIt",
      ".npm/_cacache", ".cache/uv/archive-v0/abc", "Downloads/App.dmg", "Downloads/projet.zip", ".Trash/vieux", mac.lieux.temporaires + "/oublie",
      mac.lieux.tmp + "/claude-\(geteuid())/s/123",
    ] { #expect(c.contains(attendu), "manque \(attendu)") }
    for interdit in ["Documents", "Local Storage", "com.apple", "inconnu", "photos.zip", "Downloads/projet/"] {
      #expect(!c.contains { $0.contains(interdit) }, "\(interdit) proposé")
    }
  }

  @Test func neCocheDAvanceQueCeQuiSeRefait() {
    remplir()
    let risques = mac.analyser(dans: 10).elements.filter { !$0.sansRisque }
    let c = Set(risques.flatMap { $0.morceaux.flatMap(\.chemins) })
    for chemin in ["Downloads/App.dmg", "Downloads/projet.zip", ".Trash/vieux"] { #expect(c.contains(mac.lieux.chezMoi(chemin))) }
    // Les fichiers de l'utilisateur vont à la corbeille, jamais effacés d'un coup.
    #expect(risques.filter { $0.genre == .installateurs }.allSatisfy { $0.sort == .corbeille })
  }

  @Test func sansLAccesCompletNeRegardePasLesDossiersGardes() {
    remplir()
    mac.fichier("Library/Containers/com.exemple.app/Data/Library/Caches/images")
    #expect(chemins(mac.analyser(dans: 10)).contains { $0.contains("Containers") })
    mac.lieux.complet = false
    let c = chemins(mac.analyser(dans: 10))
    #expect(c.contains(".npm/_cacache"))
    for garde in [".Trash", "Downloads", "Containers"] { #expect(!c.contains { $0.contains(garde) }, "\(garde)") }
  }

  /// Un dossier temporaire encore en service n'est pas lu en entier. Ce qui est proposé pèse pareil, mesuré à part et jusqu'au bout.
  @Test func neLitPasEnEntierCeQuiSertEncore() {
    remplir()
    let t = mac.lieux.temporaires
    for i in 0..<30 { mac.fichier(t + "/vivant/\(i)/a") }
    mac.vieillir(mac.fichier(t + "/vivant/b"), -20)
    mac.cloner(t + "/vivant/0/a", t + "/oublie/copie")
    let regles = Catalogue(lieux: mac.lieux, apps: Applications.installees(mac.lieux.applications), occupation: Occupation(prises: [])).regles()
    let a = Analyse(mac.lieux, minimum: 1, petit: 0, fils: 4), r = a.lancer(regles, Occupation(prises: []), Date().addingTimeInterval(10 * 86400))
    #expect(!chemins(r).contains { $0.contains("vivant") } && chemins(r).contains(t + "/oublie"))
    for e in r.elements {
      let m = Arpenteur(fils: 2).mesurer(e.morceaux.map(\.chemins))
      #expect(m.octets(Set(e.morceaux.indices)) == e.octets, "\(e.titre)")
    }
    let entier = Arpenteur(fils: 2)
    _ = entier.mesurer([[t + "/vivant"]])
    #expect(entier.avancement == 61 && a.avancement < 61)
  }

  /// Deux règles se partagent un dossier selon son âge : il se lit en entier dès que l'une des deux peut le prendre.
  @Test func laRegleLaMoinsExigeanteDecide() {
    let c = mac.lieux.temporaires + "/a"
    mac.fichier(c + "/b/c")
    for repos in [(30.0, 0.0), (0, 30), (30, 2), (2, 30)] {
      let regles = [("une", repos.0), ("deux", repos.1)].map { Regle($0, $0, .temporaires, repos: $1, "", [.init("a", [c])]) }
      let e = Analyse(mac.lieux, minimum: 1, petit: 0, fils: 2).lancer(regles, Occupation(prises: []), Date().addingTimeInterval(10 * 86400)).elements
      #expect(e.map(\.id) == [repos.0 < repos.1 ? "une" : "deux"] && e.first?.octets == 64 << 10, "\(repos)")
    }
  }

  @Test func chaqueCheminNEstProposeQuUneFois() {
    remplir()
    let tous = mac.analyser(dans: 10).elements.flatMap { $0.morceaux.flatMap(\.chemins) }.sorted()
    #expect(Set(tous).count == tous.count)
    for (a, b) in zip(tous, tous.dropFirst()) { #expect(!b.hasPrefix(a + "/"), "\(b) est dans \(a)") }
  }

  @Test func toutCeQuiEstProposePasseLaGarde() {
    remplir()
    let garde = Garde(mac.lieux)
    for e in mac.analyser(dans: 10).elements { for c in e.morceaux.flatMap(\.chemins) { #expect(garde.refus(c, e.sort) == nil, "\(c)") } }
  }

  @Test func laisseCeQuiSert() {
    remplir()
    let tenu = mac.lieux.chezMoi(".cache/uv/archive-v0/abc")
    mac.fichier(".cache/uv/archive-v0/libre/lib")
    let o = Occupation(prises: [.init(chemin: tenu + "/lib", programme: "Python", executable: "/usr/bin/python3")])
    let uv = mac.analyser(o).elements.first { $0.id == "uv" }
    #expect(uv?.morceaux.map(\.nom) == ["libre"])
    #expect(uv?.laisses == 1 && uv?.laissesPar == "Python")
  }

  @Test func ditQuelleAppFermer() {
    remplir()
    let discord = mac.app("Discord", "com.hnc.Discord").chemin
    let ouverte = Occupation(prises: [], departs: [discord + "/Contents/MacOS/Discord": Date()])
    #expect(mac.analyser(ouverte).elements.first { $0.titre == "Cache de Discord" }?.ouverte?.nom == "Discord")
    // Un petit programme resté derrière ne veut pas dire que l'app est ouverte.
    let reste = Occupation(prises: [], departs: [discord + "/Contents/Helpers/Licence.app/Contents/MacOS/Licence": Date()])
    #expect(mac.analyser(reste).elements.first { $0.titre == "Cache de Discord" }?.ouverte == nil)
  }

  @Test func reconnaitUneAppRangeeDansUneAutre() {
    #expect(Occupation.apps("/Applications/Docker.app/Contents/MacOS/Docker Desktop.app/Contents/MacOS/Docker Desktop") == [
      "/Applications/Docker.app", "/Applications/Docker.app/Contents/MacOS/Docker Desktop.app",
    ])
    #expect(Occupation.apps("/Applications/Unity.app/Contents/Frameworks/Licence.app/Contents/MacOS/Licence") == ["/Applications/Unity.app/Contents/Frameworks/Licence.app"])
    #expect(Occupation.apps("/usr/bin/tail").isEmpty)
  }

  @Test func attendQueLesTemporairesSoientVieux() {
    remplir()
    func ids(_ jours: Double) -> Set<String> { Set(mac.analyser(dans: jours).elements.map(\.id)) }
    #expect(ids(0).isDisjoint(with: ["temporaires", "temporaires-recents", "claude-sessions"]))
    #expect(ids(2).contains("temporaires-recents") && !ids(2).contains("temporaires"))
    #expect(ids(4).isSuperset(of: ["temporaires", "claude-sessions"]) && !ids(4).contains("temporaires-recents"))
  }

  @Test func neCocheJamaisUnDocumentDAvance() {
    let t = mac.lieux.temporaires
    for f in ["quit.blend", "rendu/scenes/Plan 3_autosave.BLEND", "oublie/a", "oublie/notes.txt"] { mac.fichier(t + "/" + f) }
    mac.fichier(mac.lieux.chezMoi("Library/Caches/com.exemple.dessin/copies/affiche.psd"))
    mac.fichier(mac.lieux.chezMoi("Library/Caches/com.exemple.musique/a"))
    let e = mac.analyser(dans: 4).elements
    func chemins(_ sur: Bool) -> Set<String> { Set(e.filter { $0.sansRisque == sur }.flatMap(\.morceaux).flatMap(\.chemins)) }
    // Une sauvegarde de secours ne se refait pas : on la montre, sans la cocher.
    #expect(chemins(false) == [t + "/quit.blend", t + "/rendu"])
    // Un cache qui garde un document n'est plus vraiment un cache : on n'en parle même pas.
    #expect(chemins(true) == [t + "/oublie", mac.lieux.chezMoi("Library/Caches/com.exemple.musique")])
  }

  @Test func laisseUnDossierTemporaireQuiAUnePrise() {
    // Le chemin d'une prise tient en 104 octets : ce faux Mac-là est rangé au plus court. Changer de dossier courant pour la créer ferait
    // échouer les commandes que d'autres essais lancent au même moment.
    let mac = FauxMac("/tmp"), dossier = mac.lieux.temporaires + "/service"
    mac.fichier(dossier + "/a")
    let s = socket(AF_UNIX, SOCK_STREAM, 0)
    defer { close(s) }
    var a = sockaddr_un()
    a.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: Array((dossier + "/s").utf8)) }
    let lie = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    #expect(lie == 0)
    #expect(!mac.analyser(dans: 10).elements.contains { $0.id == "temporaires" })
  }

  @Test func gardeLesVersionsDeUnityQuUnProjetDemande() {
    let editeurs = mac.lieux.applications[0] + "/Unity/Hub/Editor"
    for v in ["2021.3.39f1", "6000.3.26f1"] { mac.fichier(editeurs + "/\(v)/Unity.app/Contents/MacOS/Unity") }
    #expect(!mac.analyser().elements.contains { $0.id == "unity-versions" }, "sans projet connu, il ne sait pas laquelle garder")
    let fiche = mac.fichier("cours/jeu/ProjectSettings/ProjectVersion.txt")
    try! "m_EditorVersion: 6000.3.26f1\nm_EditorVersionWithRevision: 6000.3.26f1 (abc)\n".write(toFile: fiche, atomically: true, encoding: .utf8)
    #expect(mac.analyser().elements.first { $0.id == "unity-versions" }?.morceaux.map(\.nom) == ["Unity 2021.3.39f1"])
  }

  @Test func neComptePasUnModelePartage() {
    let hub = ".cache/huggingface/hub"
    for (modele, gros) in [("models--a--un", ["1", "commun"]), ("models--b--deux", ["2", "commun"])] {
      mac.fichier("\(hub)/\(modele)/refs/main", ko: 4)
      mac.dossier(mac.lieux.chezMoi("\(hub)/\(modele)/blobs"))
      for g in gros {
        mac.fichier("\(hub)/blobs/xx/\(g)", ko: 256)
        symlink("../../blobs/xx/\(g)", mac.lieux.chezMoi("\(hub)/\(modele)/blobs/\(g)"))
      }
    }
    let m = mac.analyser().elements.first { $0.id == "modeles" }
    #expect(m?.morceaux.map(\.nom).sorted() == ["a/un", "b/deux"])
    #expect(m?.morceaux.allSatisfy { !$0.chemins.contains { $0.hasSuffix("commun") } && $0.chemins.count == 2 } == true)
  }

  @Test func gardeLeCloneDUnChromeOuvert() {
    let chrome = mac.app("Google Chrome", "com.google.Chrome").chemin
    mac.fichier(mac.lieux.clones + "/com.google.Chrome.code_sign_clone/code_sign_clone.a/x")
    let depuisHier = Occupation(prises: [], departs: [chrome + "/Contents/MacOS/Google Chrome": Date().addingTimeInterval(-86400)])
    #expect(!mac.analyser(depuisHier).elements.contains { $0.id == "clones-com.google.Chrome" })
    #expect(mac.analyser().elements.contains { $0.id == "clones-com.google.Chrome" })
  }

  @Test func retrouveLesRestesExactsDUneApp() {
    let notion = mac.app("Notion", "notion.id"), agenda = mac.app("Notion Calendar", "com.cron.electron")
    for c in [
      "Library/Application Support/Notion/a", "Library/Preferences/notion.id.plist", "Library/Application Support/Notion Calendar/b", "Library/Caches/notion.id.ShipIt/c",
      "Library/Group Containers/ABC123.notion.id/d", "Library/Preferences/com.cron.electron.plist",
    ] { mac.fichier(c) }
    let restes = Applications.installees(mac.lieux.applications).restes(de: [notion, agenda], mac.lieux)
      .map { $0.map { $0.replacingOccurrences(of: mac.lieux.maison + "/Library/", with: "") } }
    #expect(restes[0] == ["Application Support/Notion", "Caches/notion.id.ShipIt", "Group Containers/ABC123.notion.id", "Preferences/notion.id.plist"])
    #expect(restes[1] == ["Application Support/Notion Calendar", "Preferences/com.cron.electron.plist"])
  }

  @Test func montreLesGrosFichiersQuOnPeutJeter() {
    mac.lieux.volume = mac.racine
    for (chemin, ko) in [
      ("Movies/film.mov", 600), ("Movies/extrait.mov", 40), ("projets/scene.blend", 400), ("projets/.stfolder/a", 1), ("Pictures/Photos.photoslibrary/originals/a", 500),
      // Le morceau d'une autre app, un dossier protégé, et ce qui revient à Nettoyage.
      ("Library/Application Support/Outil/Aide.app/Contents/MacOS/Aide", 300), ("Library/Mail/boite", 700), (".npm/_cacache/gros", 800),
    ] { mac.fichier(chemin, ko: ko) }
    let disque = Exploration(mac.lieux, minimum: 100 << 10).lancer()
    let gros = Exploration.grosFichiers(disque.lots[0].enfants[0], mac.lieux, seuil: 100 << 10)
    #expect(gros.map(\.nom) == ["film.mov", "Photos.photoslibrary", "scene.blend"])
    #expect(gros.map(\.refus) == [nil, Garde.conseils[0], nil] && gros.map(\.synchronise) == [false, false, true])
  }

  @Test func neProposePasLesRestesSiUneAutreVersionResteInstallee() {
    let un = mac.app("Blender", "org.blenderfoundation.blender")
    _ = mac.app("Blender 2", "org.blenderfoundation.blender")
    mac.fichier("Library/Application Support/Blender/reglages")
    // Le même nom sans être la même app : ce dossier est peut-être à l'autre.
    let outil = mac.app("Outil", "fr.un.outil")
    _ = mac.app("Outil", "fr.deux.outil", dans: mac.lieux.applications[0] + "/Ancien")
    mac.fichier("Library/Application Support/Outil/reglages")
    #expect(Applications.installees(mac.lieux.applications).restes(de: [un, outil], mac.lieux) == [[], []])
  }
}
