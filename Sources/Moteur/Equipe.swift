/// Des fils qui se partagent une pile de dossiers à visiter, chacun en ajoutant de nouveaux. Leurs fils à eux plutôt que ceux de Dispatch :
/// ils attendent surtout le disque, et lisent sans rien télécharger d'iCloud.
///
/// Une seule pile pour tous : les fils restent voisins dans l'arborescence, et le noyau garde si peu de métadonnées en mémoire (64 Mo) qu'une
/// pile par fil en fait relire un quart de plus sur le disque.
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

/// Fait un même travail sur chaque élément, sur tous les cœurs, et rend les résultats dans l'ordre.
func enParallele<E, T>(_ elements: [E], parPaquetsDe taille: Int = 1, _ travail: (E) -> T) -> [T] {
  let paquets = (elements.count + taille - 1) / taille
  return [T](unsafeUninitializedCapacity: elements.count) { place, combien in
    nonisolated(unsafe) let debut = place.baseAddress
    DispatchQueue.concurrentPerform(iterations: paquets) { p in
      for i in p * taille..<min((p + 1) * taille, elements.count) { (debut! + i).initialize(to: travail(elements[i])) }
    }
    combien = elements.count
  }
}

/// Les projets Unity d'un dossier : ceux qui ont un `ProjectSettings/ProjectVersion.txt`.
func projetsUnity(_ racine: String, avec equipe: Equipe<(String, Int)>, profondeur: Int = 9, fils: Int = 8) -> [String] {
  let ignores: Set<String> = [
    "node_modules", "Library", ".git", ".venv", ".Trash", "Temp", "PackageCache", ".cache", ".npm", ".bun", ".local", "site-packages", "Assets",
  ]
  var projets: [String] = []
  equipe.visiter([(racine, profondeur)], fils: fils, etat: { [String]() }) { tache, trouves, _, suite in
    let (dossier, reste) = tache
    var lus = 0
    // Ni un autre disque, ni ce qui est resté dans le nuage.
    guard reste == profondeur || attributs(dossier).map({ !$0.estMontage && !$0.estDansLeNuage }) ?? false else { return 0 }
    let fd = open(dossier, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return 0 }
    defer { close(fd) }
    lireNoms(fd) { nom, estDossier in
      lus += 1
      guard estDossier else { return }
      if nom == "ProjectSettings" { trouves.append(dossier) }
      if reste > 0, !ignores.contains(nom), !nom.hasSuffix(".app"), !nom.hasSuffix(".photoslibrary") { suite.append((dossier + "/" + nom, reste - 1)) }
    }
    return lus
  } rendre: {
    projets += $0
  }
  return projets.filter { access($0 + "/ProjectSettings/ProjectVersion.txt", R_OK) == 0 }
}
