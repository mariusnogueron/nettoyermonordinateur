#if CAPTURES
  import AppKit
  import Moteur
  import SwiftUI

  /// Le banc d'essai de l'interface : l'app dans une fenêtre jamais affichée, qu'on photographie et dont on presse les boutons.
  /// Construit seulement par `captures.sh`, jamais dans l'app livrée.
  @MainActor final class Banc {
    let atelier: Atelier
    private let dossier: String
    private let fenetre: NSWindow
    private var rates = 0

    private final class Coulisse: NSWindow {
      /// Un tableau suit la vraie souris pendant un clic : ici, elle reste où l'on a cliqué.
      var souris = NSPoint.zero
      override var mouseLocationOutsideOfEventStream: NSPoint { souris }
      override func constrainFrameRect(_ r: NSRect, to _: NSScreen?) -> NSRect { r }
      override var canBecomeKey: Bool { true }
      override var isKeyWindow: Bool { true }
      override var isMainWindow: Bool { true }
    }

    init(_ atelier: Atelier, vers dossier: String, taille: NSSize = NSSize(width: 1120, height: 760)) {
      self.atelier = atelier
      self.dossier = dossier
      try? FileManager.default.createDirectory(atPath: dossier, withIntermediateDirectories: true)
      fenetre = Coulisse(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: taille), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
      fenetre.titlebarAppearsTransparent = true
      fenetre.titleVisibility = .hidden
      fenetre.contentView = NSHostingView(rootView: Contenu(atelier: atelier).frame(width: taille.width, height: taille.height))
      fenetre.orderBack(nil)
      attendre(0.5)
    }

    func attendre(_ secondes: Double) { RunLoop.main.run(until: Date().addingTimeInterval(secondes)) }

    @discardableResult func attendre(_ quoi: String, _ secondes: Double = 150, _ vrai: () -> Bool) -> Bool {
      let fin = Date().addingTimeInterval(secondes)
      while !vrai(), Date() < fin { attendre(0.05) }
      return verifier(vrai(), quoi)
    }

    @discardableResult func verifier(_ vrai: Bool, _ quoi: String) -> Bool {
      print("\(vrai ? "ok    " : "RATÉ  ") \(quoi)")
      if !vrai { rates += 1 }
      return vrai
    }

    /// La fenêtre, ou la feuille posée dessus, telle que macOS la compose, même hors de l'écran.
    func photo(_ nom: String, sombre: Bool = false) {
      let f = fenetre.attachedSheet ?? fenetre
      f.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
      attendre(0.6)
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      p.arguments = ["-x", "-o", "-l\(f.windowNumber)", "\(dossier)/\(nom)\(sombre ? "-sombre" : "").png"]
      try? p.run()
      while p.isRunning { attendre(0.02) }
    }

    func photos(_ nom: String) {
      photo(nom)
      photo(nom, sombre: true)
    }

    /// macOS garde pour lui le premier clic sur une app inactive ; ici elle l'est toujours.
    private func accepterLePremierClic(_ v: NSView) {
      let bloc: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
      method_setImplementation(class_getInstanceMethod(object_getClass(v), #selector(NSView.acceptsFirstMouse(for:)))!, imp_implementationWithBlock(bloc))
      v.subviews.forEach(accepterLePremierClic)
    }

    /// Un clic, comme celui de la souris. Le point part du coin en haut à gauche de la fenêtre, ou de sa feuille.
    func cliquer(_ x: CGFloat, _ y: CGFloat, touches: NSEvent.ModifierFlags = []) {
      let f = fenetre.attachedSheet ?? fenetre
      f.contentView.map(accepterLePremierClic)
      let p = NSPoint(x: x, y: f.frame.height - y)
      (f as? Coulisse)?.souris = p
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let e = NSEvent.mouseEvent(
          with: type, location: p, modifierFlags: touches, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: f.windowNumber, context: nil, eventNumber: 0,
          clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
        if type == .leftMouseDown { NSApp.postEvent(NSEvent.mouseEvent(
          with: .leftMouseUp, location: p, modifierFlags: touches, timestamp: ProcessInfo.processInfo.systemUptime + 0.05, windowNumber: f.windowNumber, context: nil, eventNumber: 0,
          clickCount: 1, pressure: 0)!, atStart: false) }
        if let e, type == .leftMouseDown { f.sendEvent(e) }
      }
      // Un suivi de souris a pu avaler le relâchement ; sinon il attend encore dans la file.
      while let e = NSApp.nextEvent(matching: .leftMouseUp, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) { f.sendEvent(e) }
      attendre(0.4)
    }

    /// La vraie app et sa vraie fenêtre, celle que fait SwiftUI, glissée derrière le fond d'écran avant de paraître.
    private static func vraieFenetre(vers dossier: String) {
      try? FileManager.default.createDirectory(atPath: dossier, withIntermediateDirectories: true)
      let selecteur = #selector(NSWindow.order(_:relativeTo:)), methode = class_getInstanceMethod(NSWindow.self, selecteur)!
      typealias Montrer = @convention(c) (NSWindow, Selector, Int, Int) -> Void
      let montrer = unsafeBitCast(method_getImplementation(methode), to: Montrer.self)
      let cacher: @convention(block) (NSWindow, Int, Int) -> Void = { f, place, autre in
        f.collectionBehavior = [.canJoinAllSpaces, .stationary]
        f.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        montrer(f, selecteur, place, autre)
      }
      method_setImplementation(methode, imp_implementationWithBlock(cacher))

      func photo(_ nom: String) {
        guard let f = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width > 400 }) else { return print("RATÉ   pas de fenêtre") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(f.windowNumber)", "\(dossier)/\(nom).png"]
        try? p.run()
        while p.isRunning { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        print("ok     \(nom) : fenêtre de \(Int(f.frame.width)) × \(Int(f.frame.height)), couche \(f.level.rawValue), active : \(NSApp.isActive)")
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 4) { photo("1-lecture") }
      DispatchQueue.main.asyncAfter(deadline: .now() + (dossier.hasSuffix("court") ? 6 : 50)) {
        photo("2-choix")
        exit(0)
      }
      NettoyerMonOrdinateur.main()
    }

    static func lancer(_ arguments: [String]) {
      // Avec un tiret : sans lui, macOS prendrait le dossier pour un document à ouvrir, et n'ouvrirait pas la fenêtre.
      if arguments[0] == "-fenetre" { return vraieFenetre(vers: arguments[1]) }
      _ = NSApplication.shared
      NSApp.setActivationPolicy(.accessory)
      let quoi = arguments[0], vers = arguments[1]
      let journal = NSTemporaryDirectory() + "nettoyermonordinateur-captures-\(getpid()).json", historique = Historique(journal)
      let haut = arguments.firstIndex(of: "--haut").flatMap { Double(arguments[$0 + 1]) } ?? 760
      let faux = quoi == "parcours" ? FauxDisque() : nil
      let banc = Banc(
        Atelier(faux?.lieux ?? .duMac, historique: historique, acces: { !arguments.contains("--sans-acces") }), vers: vers, taille: NSSize(width: 1120, height: haut))
      switch quoi {
      case "nettoyage": banc.nettoyage()
      case "disque": banc.disqueEntier()
      case "applications": banc.applications()
      case "parcours": banc.parcours(faux!)
      default: print("nettoyage, disque, applications ou parcours")
      }
      faux?.demonter()
      try? FileManager.default.removeItem(atPath: journal)
      UserDefaults.standard.removePersistentDomain(forName: ProcessInfo.processInfo.processName)
      exit(banc.rates == 0 ? 0 : 1)
    }

    private func nettoyage() {
      attendre("l’analyse démarre seule", 5) { if case .analyse = atelier.etape { true } else { false } }
      attendre(3)
      photo("1-analyse")
      attendre("l’analyse finit") { atelier.etape == .choix }
      photos("2-choix")
      guard !atelier.acces else { return }
      for (i, e) in [Ecran.fichiers, .applications, .carte].enumerated() {
        atelier.ecran = e
        attendre(0.3)
        photo("\(3 + i)-sans-acces")
      }
    }

    private func disqueEntier() {
      atelier.ecran = .carte
      attendre(0.3)
      photo("1-carte-invite")
      let debut = Date()
      atelier.fouiller()
      attendre(4)
      photo("2-carte-lecture")
      attendre("le disque est lu", 280) { atelier.fouille == .faite }
      print("lu en \(Int(Date().timeIntervalSince(debut))) s")
      photos("3-carte")
      // Les dossiers qui reviennent partout, réunis par nom : de quoi trouver de nouvelles règles.
      var parNom: [String: Int64] = [:]
      func compter(_ n: Noeud) {
        if ["node_modules", ".venv", "venv", "Pods", "target", "build", "dist", ".next", "DerivedData", "Library", ".git", "Intermediates.noindex", "__pycache__"].contains(n.nom), n.parent?.nom != atelier.lieux.maison.split(separator: "/").last.map(String.init) {
          parNom[n.nom, default: 0] += n.octets
        } else { n.enfants.forEach(compter) }
      }
      atelier.ici.map(compter)
      print(parNom.sorted { $0.value > $1.value }.map { "       \($0.value.enOctets)  \($0.key)" }.joined(separator: "\n"))
      cliquer(700, 400)
      verifier(atelier.ici?.parent != nil, "un clic sur une tuile entre dans \(atelier.ici.map(Exploration.chemin) ?? "?")")
      photos("4-dossier")
      cliquer(191, 190)
      verifier(atelier.ici?.parent == nil, "remonter revient au disque entier")
      atelier.ecran = .fichiers
      photos("5-fichiers")
    }

    /// Un vrai nettoyage, bouton après bouton, sur un disque fabriqué.
    private func parcours(_ faux: FauxDisque) {
      attendre("l’analyse finit", 20) { atelier.etape == .choix }
      print(atelier.elements.map { "       \($0.octets.enOctets)  \($0.titre) \($0.sansRisque ? "(coché)" : "")" }.joined(separator: "\n"))
      let tout = atelier.gain
      cliquer(500, 299)
      photo("1-deplie")
      cliquer(1000, 299)
      cliquer(196, 246)
      verifier(atelier.gain == tout - atelier.elements[0].octets, "décocher la première ligne retire ses octets du total")
      cliquer(196, 246)
      verifier(atelier.gain == tout, "la recocher les remet")
      cliquer(196, 200)
      verifier(atelier.choix.isEmpty, "la case du groupe décoche tout")
      cliquer(196, 200)
      verifier(atelier.gain == tout, "puis recoche tout")

      cliquer(1026, 65)
      attendre("la confirmation s’ouvre", 3) { fenetre.attachedSheet != nil }
      photos("2-confirmation")
      let libre = Disque.lire(faux.lieux.volume).libre
      if let f = fenetre.attachedSheet { cliquer(f.frame.width - 80, f.frame.height - 40) }
      attendre("le nettoyage finit", 30) { atelier.etape == .fini }
      attendre(0.5)
      photos("3-bilan")
      let rendu = Disque.lire(faux.lieux.volume).libre - libre
      verifier(abs(rendu - tout) < 5_000_000, "annoncé \(tout.enOctets), rendu \(rendu.enOctets), affiché \((atelier.dernier?.rendu ?? 0).enOctets)")
      verifier(!faux.existe(".npm/_cacache") && !faux.existe("Library/Application Support/Notion/Cache"), "les caches sont partis")
      verifier(faux.existe("Library/Application Support/Notion/notes.db") && faux.existe("Documents/memoire.pages"), "les données sont là")
      cliquer(1026, 65)
      verifier(atelier.etape == .choix, "continuer revient à la liste")
      photo("4-vide")

      // Un programme se met à lire un cache déjà coché : il reste, et le bilan le dit.
      let lu = "Library/Application Support/Notion/Cache/data_2"
      faux.fichier(faux.lieux.chezMoi(lu), 40)
      faux.fichier(faux.lieux.chezMoi(".npm/_cacache/content-v2/b"), 30)
      atelier.analyser()
      attendre("une seconde analyse finit", 20) { atelier.etape == .choix }
      print(atelier.elements.map { "       \($0.octets.enOctets)  \($0.titre), laissés \($0.laisses) \($0.laissesPar ?? "")" }.joined(separator: "\n"))
      let lecteur = Process()
      lecteur.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
      lecteur.arguments = ["-f", faux.lieux.chezMoi(lu)]
      lecteur.standardOutput = FileHandle.nullDevice
      try? lecteur.run()
      attendre(0.3)
      cliquer(1036, 65)
      if let f = fenetre.attachedSheet { cliquer(f.frame.width - 80, f.frame.height - 40) }
      attendre("le second nettoyage finit", 30) { atelier.etape == .fini }
      attendre(0.5)
      photos("4-echec")
      verifier(faux.existe(lu) && !faux.existe(".npm/_cacache"), "ce qui sert est resté, le reste est parti")
      verifier(atelier.dernier?.echecs.map(\.raison) == ["tail s’en sert."], "le bilan dit pourquoi : \(atelier.dernier?.echecs.map(\.raison) ?? [])")
      lecteur.terminate()
      cliquer(1026, 65)
      atelier.ecran = .historique
      photos("5-historique")

      // Les gros fichiers : jeter, puis annuler.
      atelier.ecran = .fichiers
      attendre(0.4)
      photo("6-fichiers-invite")
      cliquer(634, 541)
      attendre("le disque est lu", 20) { atelier.fouille == .faite }
      let film = "Movies/film-de-vacances.mov"
      print(atelier.gros.map { "       \($0.octets.enOctets)  \($0.nom)" }.joined(separator: "\n"))
      verifier(atelier.gros.first?.nom == "film-de-vacances.mov", "le plus gros fichier est le film")
      attendre(0.5)
      cliquer(500, 257)
      photos("7-fichiers")
      cliquer(1017, 65)
      attendre("le film est à la corbeille", 5) { !faux.existe(film) }
      photos("8-annuler")
      verifier(atelier.gros.first?.nom != "film-de-vacances.mov", "il quitte la liste")
      cliquer(865, 746)
      verifier(faux.existe(film) && atelier.gros.contains { $0.nom.hasPrefix("film") }, "annuler le remet, sur le disque et dans la liste")

      // La carte : entrer, remonter, jeter un dossier.
      atelier.ecran = .carte
      attendre(0.5)
      photo("9-carte")
      let poids = atelier.ici!.octets
      cliquer(700, 400)
      verifier(atelier.ici?.parent != nil, "un clic sur une tuile entre dans « \(atelier.ici?.nom ?? "?") »")
      photos("10-dossier")
      cliquer(191, 190)
      verifier(atelier.ici?.parent == nil, "remonter revient au disque entier")
      var fini = false
      Task { _ = await atelier.jeter("Pictures", [faux.lieux.chezMoi("Pictures")], octets: 130_000_000); fini = true }
      attendre("un dossier part à la corbeille", 5) { fini }
      verifier(faux.existe("Pictures"), "un dossier de base est refusé")
      fini = false
      Task { _ = await atelier.jeter("projet", [faux.lieux.chezMoi("dev/projet")], octets: 105_000_000); fini = true }
      attendre("le dossier « projet » part", 5) { fini && !faux.existe("dev/projet") }
      verifier(atelier.ici!.octets == poids - 105_000_960 || abs(atelier.ici!.octets - poids + 105_000_000) < 100_000, "la carte s’allège de son poids")

      // Une app et ses restes.
      atelier.ecran = .applications
      attendre("les apps sont mesurées", 20) { atelier.apps != nil }
      print(atelier.apps!.map { "       \($0.total.enOctets)  \($0.app.titre), \($0.restes.count) restes" }.joined(separator: "\n"))
      attendre(0.5)
      cliquer(500, 287)
      photos("11-app")
      let app = faux.lieux.applications[0] + "/Notion.app", donnees = "Library/Application Support/Notion"
      cliquer(1036, 65)
      attendre("l’app part avec ses données", 8) { !surLeDisque(app) && !faux.existe(donnees) }
      attendre(0.5)
      photo("12-app-partie")
      verifier(atelier.apps?.count == 1, "elle quitte la liste")
      if let l = atelier.annonce?.ligne { atelier.remettre(l) }
      verifier(surLeDisque(app) && faux.existe(donnees), "annuler remet l’app et ses données")
    }

    private func surLeDisque(_ chemin: String) -> Bool { access(chemin, F_OK) == 0 }

    private func applications() {
      atelier.ecran = .applications
      attendre("les apps sont mesurées") { atelier.apps != nil }
      photo("1-applications")
      cliquer(500, 287)
      photos("2-fiche")
      print(atelier.apps!.filter { $0.app.protegee && $0.app.desinstalleur == nil }.map { "       \($0.total.enOctets)  \($0.app.titre) (mot de passe)" }.joined(separator: "\n"))
    }
  }

  /// Une image disque APFS avec un dossier personnel dedans : on peut tout y supprimer pour de vrai.
  final class FauxDisque {
    let lieux: Lieux
    private let base = vraiChemin(NSTemporaryDirectory())! + "/nettoyermonordinateur-banc-\(getpid())"
    private var volume: String { base + "/volume" }

    init() {
      let v = base + "/volume"
      try! FileManager.default.createDirectory(atPath: v, withIntermediateDirectories: true)
      Self.hdiutil("create", "-size", "2g", "-type", "SPARSE", "-fs", "APFS", "-volname", "Faux Mac", base + "/disque")
      Self.hdiutil("attach", base + "/disque.sparseimage", "-nobrowse", "-mountpoint", v)
      lieux = Lieux(maison: v + "/maison", temporaires: v + "/var/T", caches: v + "/var/C", clones: v + "/var/X", tmp: v + "/tmp", applications: [v + "/Applications"], volume: v)
      for (chemin, mo) in [
        ("Library/Caches/Adobe/After Effects/27.0/apercus.aecache", 210), (".npm/_cacache/content-v2/a", 140), (".cache/uv/archive-v0/torch/lib.so", 90),
        ("Library/Application Support/Notion/Cache/data_1", 120), ("Library/Application Support/Notion/notes.db", 8), ("Library/Caches/notion.id.ShipIt/update.zip", 60),
        ("Library/Logs/vieux.log", 12), ("Downloads/Blender-5.3.dmg", 45), ("Movies/film-de-vacances.mov", 260), ("Documents/memoire.pages", 3),
        ("Pictures/affiche.psd", 130), ("dev/projet/data.bin", 105),
      ] { fichier(lieux.chezMoi(chemin), mo) }
      for (nom, id) in [("Notion", "notion.id"), ("Blender", "org.blenderfoundation.blender")] {
        let app = lieux.applications[0] + "/\(nom).app"
        fichier(app + "/Contents/MacOS/\(nom)", nom == "Notion" ? 80 : 150)
        (["CFBundleIdentifier": id, "CFBundleShortVersionString": "5.3"] as NSDictionary).write(toFile: app + "/Contents/Info.plist", atomically: true)
      }
    }

    func demonter() {
      Self.hdiutil("detach", volume, "-force")
      try? FileManager.default.removeItem(atPath: base)
    }

    func existe(_ chemin: String) -> Bool { access(lieux.chezMoi(chemin), F_OK) == 0 }

    func fichier(_ chemin: String, _ mo: Int) {
      try! FileManager.default.createDirectory(atPath: (chemin as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
      var d = Data(count: mo * 1_000_000)
      d.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
      try! d.write(to: URL(fileURLWithPath: chemin))
    }

    private static func hdiutil(_ arguments: String...) {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
      p.arguments = arguments
      p.standardOutput = FileHandle.nullDevice
      try! p.run()
      p.waitUntilExit()
    }
  }
#endif
