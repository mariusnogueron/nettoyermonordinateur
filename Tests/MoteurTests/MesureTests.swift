import Darwin
import Foundation
import Testing

@testable import Moteur

/// 64 Ko : un multiple des blocs d'APFS, pour des comptes ronds.
private let ko64: Int64 = 64 << 10

@Suite struct MesureTests {
  let mac = FauxMac()

  func mesurer(_ lots: [String]...) -> Mesure { Arpenteur(fils: 3).mesurer(lots.map { $0.map(mac.lieux.chezMoi) }) }

  @Test func additionneLesSousDossiers() {
    mac.fichier("a/un")
    mac.fichier("a/b/c/deux")
    mac.fichier("ailleurs/trois")
    let n = mesurer(["a"]).lots[0]
    #expect(n.octets == 2 * ko64)
    #expect(n.fichiers == 2)
  }

  @Test func unDossierRetireAllegeCeuxDuDessus() throws {
    mac.fichier("a/b/c/un")
    mac.fichier("a/deux")
    let n = Arpenteur(seuil: 1, fils: 2).mesurer([[mac.lieux.chezMoi("a")]]).lots[0].enfants[0]
    let b = try #require(n.trouver("b"))
    b.retirer()
    #expect(n.octets == ko64 && n.fichiers == 1 && n.trouver("b/c") == nil)
    b.remettre()
    #expect(n.octets == 2 * ko64 && n.fichiers == 2 && n.trouver("b/c") != nil)
  }

  @Test func unCloneNeCompteQuUneFois() {
    let f = mac.fichier("a/un")
    mac.cloner(f, mac.lieux.chezMoi("a/deux"))
    mac.cloner(f, mac.lieux.chezMoi("a/b/trois"))
    #expect(mesurer(["a"]).lots[0].octets == ko64)
  }

  @Test func unCloneQuiAUnJumeauAilleursNeRendRien() {
    let f = mac.fichier("a/un")
    mac.cloner(f, mac.lieux.chezMoi("projet/un"))
    #expect(mesurer(["a"]).lots[0].octets == 0)
  }

  @Test func deuxLotsRendentEnsembleCeQuIlsPartagent() {
    let f = mac.fichier("a/un")
    mac.cloner(f, mac.lieux.chezMoi("b/un"))
    mac.fichier("b/seul")
    let m = mesurer(["a"], ["b"])
    #expect(m.octets([0]) == 0)
    #expect(m.octets([1]) == ko64)
    #expect(m.octets([0, 1]) == 2 * ko64)
  }

  @Test func unCloneModifieNeRendQueCeQuiAChange() {
    let f = mac.fichier("a/un", ko: 1024)
    let g = mac.lieux.chezMoi("b/un")
    mac.cloner(f, g)
    let h = FileHandle(forWritingAtPath: g)!
    h.write(Data(repeating: 7, count: Int(ko64)))
    try! h.synchronize()
    try! h.close()
    let octets = mesurer(["b"]).lots[0].octets
    #expect(octets >= ko64 && octets < 512 << 10)
  }

  /// Il tient toujours un bloc, et aucun n'est à lui : sa taille sur le disque ne suffit pas à dire ce qu'il rend.
  @Test func unCloneRaccourciNeRendRien() {
    let g = mac.lieux.chezMoi("b/un")
    mac.cloner(mac.fichier("a/un"), g)
    truncate(g, 4096)
    #expect(mesurer(["b"]).lots[0].octets == 0)
  }

  /// Le nombre d'exemplaires se demande d'un coup là où il y a des clones, un par un ailleurs : le compte est le même.
  @Test func reconnaitLesClonesOuQuIlsSoient() {
    for d in ["a", "a/b", "a/b/c", "a/d", "a/d/e"] {
      mac.fichier(d + "/seul")
      if d.count % 4 == 1 { mac.cloner(mac.fichier(d + "/un"), mac.lieux.chezMoi(d + "/deux")) }
    }
    for fils in 1...3 { #expect(Arpenteur(fils: fils).mesurer([[mac.lieux.chezMoi("a")]]).lots[0].octets == 8 * ko64) }
  }

  @Test func unLienDurNeRendRienTantQuUnAutreNomReste() {
    let f = mac.fichier("a/un")
    link(f, mac.lieux.chezMoi("a/deux"))
    #expect(mesurer(["a"]).lots[0].octets == ko64)
    mac.dossier(mac.lieux.chezMoi("b"))
    link(f, mac.lieux.chezMoi("b/trois"))
    #expect(mesurer(["a"]).lots[0].octets == 0)
    #expect(mesurer(["a"], ["b"]).octets([0, 1]) == ko64)
  }

  @Test func unCloneAPlusieursNomsRevientAvecLeDernier() {
    let f = mac.fichier("a/un")
    link(f, mac.lieux.chezMoi("a/meme"))
    mac.cloner(f, mac.lieux.chezMoi("a/clone"))
    #expect(mesurer(["a"]).lots[0].octets == ko64)
  }

  @Test func neSuitPasLesLiens() {
    mac.fichier("gros/fichier", ko: 512)
    mac.dossier(mac.lieux.chezMoi("a"))
    symlink(mac.lieux.chezMoi("gros"), mac.lieux.chezMoi("a/lien"))
    #expect(mesurer(["a"]).lots[0].octets == 0)
  }

  @Test func ditCeQuIlNaPasPuLire() {
    mac.fichier("a/ferme/un")
    chmod(mac.lieux.chezMoi("a/ferme"), 0)
    defer { chmod(mac.lieux.chezMoi("a/ferme"), 0o700) }
    #expect(mesurer(["a"]).lots[0].refuses == 1)
  }

  @Test func lesGrosFichiersOntLeurNoeud() {
    mac.fichier("a/b/gros", ko: 512)
    mac.fichier("a/b/petit")
    let m = Arpenteur(seuil: 300 << 10, fils: 2).mesurer([[mac.lieux.chezMoi("a")]])
    let b = m.lots[0].enfants[0].enfants[0]
    #expect(b.enfants.map(\.nom) == ["gros"])
    #expect(b.enfants[0].chemin == mac.lieux.chezMoi("a/b/gros"))
    #expect(b.octets == 9 * ko64)
  }

  /// Demain : seuls les fichiers datés exprès plus tard ont « bougé depuis ».
  private let demain = Int64(Date().timeIntervalSince1970) + 86400

  @Test func arreteDeLireUnLotQuiABouge() {
    mac.vieillir(mac.fichier("a/recent"), -2)
    for i in 0..<20 { mac.fichier("a/\(i)/fichier") }
    mac.fichier("b/c/calme")
    let lots = ["a", "b"].map { [mac.lieux.chezMoi($0)] }, entier = Arpenteur(fils: 3), abrege = Arpenteur(fils: 3)
    let m = entier.mesurer(lots), n = abrege.mesurer(lots, calmes: [demain, demain])
    #expect(entier.avancement == 21 + 20 + 2 && abrege.avancement <= 21 + 2)
    #expect(n.lots[0].activite >= demain)
    #expect(n.lots[1].octets == m.lots[1].octets && n.lots[1].fichiers == 1 && n.lots[1].activite < demain)
  }

  @Test func unLotAbandonneNeFausseLeCompteDAucunAutre() {
    let f = mac.fichier("a/b/un"), g = mac.fichier("a/b/trois")
    mac.cloner(f, mac.lieux.chezMoi("a/b/deux"))
    link(g, mac.lieux.chezMoi("a/b/quatre"))
    mac.vieillir(mac.fichier("a/c/recent"), -2)
    // Le second contient le premier, et ne se révèle en service qu'après avoir revu ses fichiers.
    let lots = [["a/b"], ["a/b", "a/c"]].map { $0.map(mac.lieux.chezMoi) }
    #expect(Arpenteur(fils: 1).mesurer(lots, calmes: [demain, demain]).lots[0].octets == 2 * ko64)
  }

  @Test func leTravailRepartiGardeLOrdre() {
    for n in [0, 1, 7, 8, 9, 1000] { #expect(enParallele(Array(0..<n), parPaquetsDe: 8) { $0 * 3 } == (0..<n).map { $0 * 3 }) }
  }

  @Test func ecritLesTaillesCommeLeFinder() {
    #expect(Int64(71_340_000_000).enOctets == "71,3\u{A0}Go")
    #expect(Int64(124_400_000_000).enOctets == "124\u{A0}Go")
    #expect(Int64(999_960_000).enOctets == "1,0\u{A0}Go")
    #expect(Int64(12_000_000).enOctets == "12\u{A0}Mo")
    #expect(Int64(0).enOctets == "0\u{A0}Ko")
    #expect(1_204_000.enFrancais == "1\u{202F}204\u{202F}000")
  }
}
