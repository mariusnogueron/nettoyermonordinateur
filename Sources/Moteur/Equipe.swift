/// Des fils qui se partagent une pile de dossiers à visiter, chacun en ajoutant de nouveaux. Leurs fils à eux plutôt que ceux de Dispatch :
/// ils attendent surtout le disque, et lisent sans rien télécharger d'iCloud.
import Darwin
import Foundation

final class Equipe<Tache>: @unchecked Sendable {
  private let verrou = NSCondition()
  private var pile: [Tache] = []
  private var actifs = 0
  private var arrete = false
  private var vus = 0

  /// Le nombre d'éléments déjà lus.
  var avancement: Int { verrou.withLock { vus } }

  func arreter() {
    verrou.withLock {
      arrete = true
      verrou.broadcast()
    }
  }

  /// Visite tout, et rend la main à la fin. `visite` reçoit une tâche, l'état de son fil, un tampon, et la liste où poser les nouvelles
  /// tâches ; elle renvoie le nombre d'éléments lus. `rendre` recueille l'état de chaque fil, l'un après l'autre.
  func visiter<Etat>(
    _ depart: [Tache], fils: Int, etat: @escaping () -> Etat,
    _ visite: @escaping (Tache, inout Etat, UnsafeMutableRawBufferPointer, inout [Tache]) -> Int, rendre: @escaping (Etat) -> Void
  ) {
    pile = depart.reversed()
    let groupe = DispatchGroup()
    for _ in 0..<fils {
      groupe.enter()
      let fil = Thread {
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        self.travailler(etat(), visite, rendre)
        groupe.leave()
      }
      fil.qualityOfService = .userInitiated
      fil.start()
    }
    groupe.wait()
  }

  private func travailler<Etat>(
    _ etat: Etat, _ visite: (Tache, inout Etat, UnsafeMutableRawBufferPointer, inout [Tache]) -> Int, _ rendre: (Etat) -> Void
  ) {
    let tampon = UnsafeMutableRawBufferPointer.allocate(byteCount: 256 << 10, alignment: 16)
    defer { tampon.deallocate() }
    var etat = etat
    var trouvees: [Tache] = []
    verrou.lock()
    while true {
      while pile.isEmpty, actifs > 0, !arrete { verrou.wait() }
      if pile.isEmpty || arrete { break }
      let tache = pile.removeLast()
      actifs += 1
      verrou.unlock()

      trouvees.removeAll(keepingCapacity: true)
      let lus = visite(tache, &etat, tampon, &trouvees)

      verrou.lock()
      actifs -= 1
      vus += lus
      pile.append(contentsOf: trouvees)
      if trouvees.count > 1 || actifs == 0 { verrou.broadcast() }
    }
    rendre(etat)
    verrou.broadcast()
    verrou.unlock()
  }
}

/// Les projets Unity d'un dossier : ceux qui ont un `ProjectSettings/ProjectVersion.txt`.
func projetsUnity(_ racine: String, avec equipe: Equipe<(String, Int)>, profondeur: Int = 9, fils: Int = 8) -> [String] {
  let ignores: Set<String> = [
    "node_modules", "Library", ".git", ".venv", ".Trash", "Temp", "PackageCache", ".cache", ".npm", ".bun", ".local", "site-packages", "Assets",
  ]
  var projets: [String] = []
  equipe.visiter([(racine, profondeur)], fils: fils, etat: { [String]() }) { tache, trouves, tampon, suite in
    let (dossier, reste) = tache
    var lus = 0
    let fd = open(dossier, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return 0 }
    defer { close(fd) }
    _ = lireDossier(fd, tampon) { nom, f in
      lus += 1
      guard f.estDossier, !f.estMontage, !f.estDansLeNuage else { return }
      let nom = String(cString: nom)
      if nom == "ProjectSettings" { trouves.append(dossier) }
      if reste > 0, !ignores.contains(nom), !nom.hasSuffix(".app"), !nom.hasSuffix(".photoslibrary") { suite.append((dossier + "/" + nom, reste - 1)) }
    }
    return lus
  } rendre: {
    projets += $0
  }
  return projets.filter { access($0 + "/ProjectSettings/ProjectVersion.txt", R_OK) == 0 }
}
