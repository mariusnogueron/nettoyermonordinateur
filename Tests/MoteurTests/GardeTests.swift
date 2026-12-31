import Darwin
import Foundation
import Testing

@testable import Moteur

@Suite struct GardeTests {
  let mac = FauxMac()
  var garde: Garde { Garde(mac.lieux) }

  @Test(arguments: [
    "Library/Caches/com.exemple.app", "Library/Logs/vieux.log", ".npm/_cacache", ".cache/uv/archive-v0/abc", ".Trash/fichier", "Library/pnpm/store/v10/files",
    "Library/Application Support/discord/Cache", "Library/Application Support/Dia/User Data/Default/Service Worker/CacheStorage",
    "Library/Containers/com.exemple.app/Data/Library/Caches/images", "Library/Application Support/Adobe/Common/Peak Files",
  ])
  func effaceCeQuiSeRefait(_ chemin: String) {
    let c = mac.fichier(chemin)
    #expect(garde.refus(c, .efface) == nil)
  }

  @Test(arguments: [
    // Des documents, des réglages, des données : jamais effacés pour de bon.
    "Documents/memoire.pages", "Desktop/photo.jpg", "Downloads/film.mov", "projets/site/main.swift", "Library/Preferences/com.exemple.plist",
    "Library/Application Support/discord/Local Storage", "Library/Application Support/Dia/User Data/Default/Service Worker/ScriptCache",
    "Library/Application Support/Dia/User Data/Default/Cookies", "Library/Containers/com.exemple.app/Data/Documents", "Library/Keychains/login.keychain-db",
    "Library/Containers/com.apple.mediaanalysisd/Data/Library/Caches/modeles", ".ssh/id_ed25519", ".claude/projects/memoire.md", ".zshrc",
    "Library/Caches/CloudKit/session", "Library/Application Support/Adobe/Cache", "Library/Mobile Documents/com~apple~CloudDocs/note.txt",
    // Leur nom commence comme un dossier qu'on vide, et s'arrête là.
    ".npmrc", ".cache-a-moi/x", "Library/Logs de voyage/jour-1",
  ])
  func neTouchePasAuReste(_ chemin: String) {
    let c = mac.fichier(chemin)
    #expect(garde.refus(c, .efface) != nil)
  }

  @Test(arguments: [
    "", "Library", "Library/Caches", "Library/Logs", ".npm", ".cache", ".Trash", "Library/Application Support", "Library/Application Support/discord",
    "Library/Containers", "Library/Containers/com.exemple.app/Data/Library/Caches",
  ])
  func nEffaceJamaisUnDossierDeBase(_ chemin: String) {
    let c = chemin.isEmpty ? mac.lieux.maison : mac.lieux.chezMoi(chemin)
    mac.dossier(c)
    #expect(garde.refus(c, .efface) != nil)
    #expect(["Library/Application Support/discord"].contains(chemin) || garde.refus(c, .corbeille) != nil || chemin.hasPrefix(".") || chemin.hasSuffix("Data/Library/Caches"))
  }

  @Test func refuseLesCheminsTordus() {
    mac.fichier("Library/Caches/a/b")
    mac.fichier("Documents/precieux")
    let m = mac.lieux.maison
    for c in [
      "Library/Caches/a", "\(m)/Library/Caches/../../Documents/precieux", "\(m)/Library/Caches/./a", "\(m)/Library/Caches//a", "\(m)/Library/Caches/a/",
      "/", "", "\(m)/Library/Caches/absent",
    ] {
      #expect(garde.refus(c, .efface) != nil, "\(c)")
      #expect(garde.refus(c, .corbeille) != nil, "\(c)")
    }
  }

  @Test func refuseUnCheminQuiPasseParUnLien() {
    mac.fichier("Documents/precieux/tout")
    mac.dossier(mac.lieux.chezMoi("Library/Caches"))
    symlink(mac.lieux.chezMoi("Documents"), mac.lieux.chezMoi("Library/Caches/lien"))
    #expect(garde.refus(mac.lieux.chezMoi("Library/Caches/lien/precieux"), .efface) != nil)
    // Le lien lui-même, si : on retire le lien, pas ce qu'il montre.
    #expect(garde.refus(mac.lieux.chezMoi("Library/Caches/lien"), .efface) == nil)
  }

  /// Pendant une analyse, la garde regarde une seule fois chaque dossier. Ses réponses doivent rester les mêmes.
  @Test func repondPareilEnSeSouvenantDesDossiers() {
    mac.fichier("Documents/precieux/tout")
    mac.fichier("projets/site/.git/HEAD")
    mac.fichier("Library/Caches/com.exemple.app/a")
    mac.fichier("Library/Caches/CloudKit/session")
    symlink(mac.lieux.chezMoi("Documents"), mac.lieux.chezMoi("Library/Caches/lien"))
    let m = mac.lieux.maison
    let chemins = (mac.inventaire().map { mac.racine + "/" + $0 } + ["/", "", "relatif/a", "/usr", "/usr/bin/true", "/Applications", "/System/Volumes/VM/x"]
      + ["/Library/Caches/lien/precieux", "/Library/Caches/absent/a", "/Library/Caches/../Caches/a", "/Library/Caches//a", "/Library/Caches/a/"].map { m + $0 })
    let connus = Garde.dessus(de: chemins)
    for c in chemins { for s in [Sort.efface, .corbeille] { #expect(garde.refus(c, s, connus) == garde.refus(c, s), "\(c)") } }
    #expect(chemins.contains { garde.refus($0, .efface, connus) == nil })
  }

  @Test func laCorbeillePrendLesFichiersPasLesFondations() {
    #expect(garde.refus(mac.fichier("Downloads/film.mov"), .corbeille) == nil)
    #expect(garde.refus(mac.app("Exemple", "com.exemple.app").chemin, .corbeille) == nil)
    for c in [
      "Pictures/Photos Library.photoslibrary/originals/1.heic", "projets/site/.git/HEAD", ".ssh/id_ed25519", "Library/Keychains/login.keychain-db",
    ] { #expect(garde.refus(mac.fichier(c), .corbeille) != nil, "\(c)") }
    #expect(garde.refus(mac.fichier(mac.lieux.applications[0] + "/Exemple.app/Contents/Resources/x"), .corbeille) != nil)
    #expect(garde.refus("/usr/bin/true", .corbeille) != nil)
    #expect(garde.refus("/System/Applications/Mail.app", .corbeille) != nil)
  }

  @Test func neJettePasCeQuiContientUnFichierProtege() {
    mac.fichier(".docker/config.json")
    #expect(garde.refus(mac.lieux.chezMoi(".docker"), .corbeille) != nil)
    #expect(garde.refus(mac.fichier(".docker-essai/x"), .corbeille) == nil)
  }

  @Test func neJettePasUnDossierQueSyncthingTient() {
    mac.dossier(mac.lieux.chezMoi("travail/notes/.stfolder"))
    mac.fichier("travail/notes/idee.txt")
    mac.fichier("travail/autre/x")
    for c in ["travail", "travail/notes"] { #expect(garde.refus(mac.lieux.chezMoi(c), .corbeille) != nil, "\(c)") }
    for c in ["travail/notes/idee.txt", "travail/autre"] { #expect(garde.refus(mac.lieux.chezMoi(c), .corbeille) == nil, "\(c)") }
  }

  /// Les vrais dossiers de ce Mac, sans rien y toucher : la garde doit refuser les plus précieux.
  @Test func refuseLesVraisDossiersDeCeMac() {
    let vrais = Garde(.duMac), m = NSHomeDirectory()
    for c in [m, m + "/Library", m + "/Documents", m + "/Desktop", "/Applications", "/Users", "/private/var", "/private/tmp", "/Library"] {
      #expect(vrais.refus(c, .efface) != nil, "\(c)")
      #expect(vrais.refus(c, .corbeille) != nil, "\(c)")
    }
  }
}
