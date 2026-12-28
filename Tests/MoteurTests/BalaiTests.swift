import Darwin
import Foundation
import Testing

@testable import Moteur

@Suite struct BalaiTests {
  let mac = FauxMac()

  private func lot(_ chemins: String..., sort: Sort = .efface) -> Lot { Lot(titre: "essai", sort: sort, octets: 0, chemins: chemins.map(mac.lieux.chezMoi)) }

  @Test func effaceLeChoixEtRienDAutre() {
    for i in 0..<30 { mac.fichier("Library/Caches/a/\(i % 5)/\(i)", ko: 1) }
    mac.fichier("Library/Caches/b/reste")
    mac.fichier("Documents/precieux")
    let avant = mac.inventaire()
    let p = mac.balai().balayer([lot("Library/Caches/a")])
    #expect(p.echecs.isEmpty)
    #expect(avant.subtracting(mac.inventaire()).allSatisfy { $0.hasPrefix("maison/Library/Caches/a") })
    #expect(!mac.existe("Library/Caches/a") && mac.existe("Library/Caches/b/reste") && mac.existe("Documents/precieux"))
  }

  @Test func neSuitPasUnLienVersAilleurs() {
    mac.fichier("Documents/precieux/memoire")
    mac.fichier("Library/Caches/a/x")
    symlink(mac.lieux.chezMoi("Documents/precieux"), mac.lieux.chezMoi("Library/Caches/a/lien"))
    symlink(mac.lieux.chezMoi("Documents/precieux/memoire"), mac.lieux.chezMoi("Library/Caches/a/lien2"))
    #expect(mac.balai().balayer([lot("Library/Caches/a")]).echecs.isEmpty)
    #expect(!mac.existe("Library/Caches/a") && mac.existe("Documents/precieux/memoire"))
  }

  @Test func laisseCeQuiEstDevenuOccupe() {
    mac.fichier("Library/Caches/a/x")
    mac.fichier("Library/Caches/b/x")
    let o = Occupation(prises: [.init(chemin: mac.lieux.chezMoi("Library/Caches/a/x"), programme: "Discord", executable: "")])
    let p = mac.balai(o).balayer([lot("Library/Caches/a", "Library/Caches/b")])
    #expect(mac.existe("Library/Caches/a/x") && !mac.existe("Library/Caches/b"))
    #expect(p.echecs.map(\.raison) == ["Discord s’en sert."])
  }

  @Test func refuseCeQueLaGardeRefuse() {
    mac.fichier("Documents/precieux")
    mac.fichier("Library/Caches/a")
    let p = mac.balai().balayer([lot("Documents/precieux"), lot("Library")])
    #expect(mac.existe("Documents/precieux"))
    #expect(p.lignes.isEmpty && p.echecs.count == 2)
  }

  @Test func effaceUnDossierEnLectureSeuleEtUnFichierVerrouille() {
    mac.fichier("Library/Caches/go/mod/a")
    chmod(mac.lieux.chezMoi("Library/Caches/go/mod"), 0o500)
    let verrouille = mac.fichier("Library/Caches/go/verrou")
    chflags(verrouille, UInt32(UF_IMMUTABLE))
    #expect(mac.balai().balayer([lot("Library/Caches/go")]).echecs.isEmpty)
    #expect(!mac.existe("Library/Caches/go"))
  }

  @Test func jetteALaCorbeillePuisRemet() {
    mac.fichier("Downloads/film.mov")
    let p = mac.balai().balayer([lot("Downloads/film.mov", sort: .corbeille)])
    #expect(!mac.existe("Downloads/film.mov") && p.lignes[0].corbeille.count == 1)
    let h = Historique(mac.racine + "/historique.json")
    h.noter(p)
    #expect(h.lire().first?.lignes == p.lignes)
    #expect(h.remettre(h.lire()[0].lignes[0]).isEmpty)
    #expect(mac.existe("Downloads/film.mov"))
  }

  @Test func uneAppQuiResteGardeSesDonnees() {
    let app = mac.app("Notion", "notion.id")
    let donnees = mac.fichier("Library/Application Support/Notion/notes")
    let o = Occupation(prises: [.init(chemin: app.chemin + "/Contents/MacOS/Notion", programme: "Notion", executable: "")])
    let l = Lot(titre: "Notion", sort: .corbeille, octets: 0, chemins: [app.chemin, (donnees as NSString).deletingLastPathComponent], solidaire: true)
    #expect(mac.balai(o).balayer([l]).lignes.isEmpty)
    #expect(mac.existe(app.chemin) && mac.existe(donnees))
    #expect(mac.balai().balayer([l]).lignes[0].combien == 2)
    #expect(!mac.existe(app.chemin) && !mac.existe(donnees))
  }

  /// Une app du système ne part qu'avec un mot de passe. Un dossier en lecture seule est refusé de la même façon.
  @Test func appelleAuSecoursQuandMacOSRefuse() throws {
    mac.fichier("protege/x")
    let d = mac.lieux.chezMoi("protege")
    chmod(d, 0o500)
    defer { chmod(d, 0o700) }
    var demandes: [String] = []
    #expect(try Balai.jeter(d) { demandes.append($0); return "/ailleurs" } == "/ailleurs")
    #expect(demandes == [d] && mac.existe("protege/x"))
    #expect(throws: Balai.Refus.motDePasse) { try Balai.jeter(d) { _ in nil } }
  }

  @Test func ditQuUnFichierEstVerrouille() {
    let f = mac.fichier("Downloads/film.mov")
    chflags(f, UInt32(UF_IMMUTABLE))
    defer { chflags(f, 0) }
    #expect(throws: Balai.Refus.verrou) { try Balai.jeter(f) { _ in "/ailleurs" } }
    #expect(mac.existe(f))
  }

  /// Un `sudo npm` laisse dans le cache des fichiers que seul l'administrateur retire. On demande la raison, sans rien supprimer.
  @Test func ditQuUnFichierEstALAdministrateur() {
    let systeme = open("/usr/bin", O_RDONLY | O_DIRECTORY)
    let mien = open((mac.fichier("Library/Caches/a/x") as NSString).deletingLastPathComponent, O_RDONLY | O_DIRECTORY)
    defer { close(systeme); close(mien) }
    #expect(Balai.raison(EACCES, "true", dans: systeme).contains("administrateur"))
    #expect(Balai.raison(EACCES, "x", dans: mien).contains("accès complet"))
  }

  @Test func neRemetPasParDessusUnNouveauFichier() {
    mac.fichier("Downloads/film.mov")
    let p = mac.balai().balayer([lot("Downloads/film.mov", sort: .corbeille)])
    let nouveau = mac.fichier("Downloads/film.mov", ko: 8)
    #expect(Historique("").remettre(p.lignes[0]).count == 1)
    #expect(attributs(nouveau)?.alloue == 8 << 10)
  }

  @Test func voitLesFichiersQueTientUnVraiProgramme() throws {
    let f = mac.fichier("Library/Caches/a/ouvert")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
    p.arguments = ["-f", f]
    p.standardOutput = FileHandle.nullDevice
    try p.run()
    defer { p.terminate() }
    usleep(300_000)
    #expect(Occupation.relever().occupant(mac.lieux.chezMoi("Library/Caches/a"))?.programme == "tail")
  }
}

/// La promesse de l'app : ce qu'elle annonce est ce que le disque rend. Vérifié sur un vrai volume APFS, dans une image disque.
@Suite(.serialized) struct PromesseTests {
  @Test func laPlaceAnnonceeEstLaPlaceRendue() throws {
    let dossier = vraiChemin(NSTemporaryDirectory())! + "/nettoyermonordinateur-image-" + UUID().uuidString.prefix(8)
    try FileManager.default.createDirectory(atPath: dossier + "/volume", withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: dossier) }
    #expect(lancer("/usr/bin/hdiutil", "create", "-size", "900m", "-type", "SPARSE", "-fs", "APFS", "-volname", "Essai", dossier + "/disque") == 0)
    #expect(lancer("/usr/bin/hdiutil", "attach", dossier + "/disque.sparseimage", "-nobrowse", "-mountpoint", dossier + "/volume") == 0)
    defer { _ = lancer("/usr/bin/hdiutil", "detach", dossier + "/volume", "-force") }

    let mac = FauxMac(dossier + "/volume", volume: dossier + "/volume")
    let paquet = mac.fichier(".cache/uv/archive-v0/numpy/lib", ko: 80 << 10)
    mac.cloner(paquet, mac.lieux.chezMoi("projet/.venv/numpy"))  // Le projet garde sa copie : rien à gagner ici.
    let double = mac.fichier(".cache/uv/archive-v0/torch/lib", ko: 60 << 10)
    mac.cloner(double, mac.lieux.chezMoi(".cache/uv/archive-v0/torch-bis/lib"))
    let lie = mac.fichier(".npm/_cacache/a", ko: 40 << 10)
    link(lie, mac.lieux.chezMoi(".npm/_cacache/b"))
    mac.fichier("Library/Caches/Adobe/After Effects/27.0/apercus", ko: 100 << 10)
    mac.fichier("Documents/precieux", ko: 20 << 10)
    sync()
    sleep(1)

    let r = mac.analyser()
    let tout = r.elements.reduce(into: Set<Int>()) { $0.formUnion($1.choix) }
    let annonce = r.octets(tout)
    #expect(annonce == Int64((60 + 40 + 100) << 20))

    let p = mac.balai().balayer(r.elements.map(\.lot))
    #expect(p.echecs.isEmpty)
    let ecart = abs(p.rendu - annonce)
    #expect(ecart < 4_000_000, "annoncé \(annonce), rendu \(p.rendu)")
    #expect(mac.existe("projet/.venv/numpy") && mac.existe("Documents/precieux"))
  }

  private func lancer(_ outil: String, _ arguments: String...) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: outil)
    p.arguments = arguments
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try? p.run()
    p.waitUntilExit()
    return p.terminationStatus
  }
}
