/// Ce qui tourne, et ce que chaque programme tient ouvert. On n'efface rien sous un programme qui s'en sert.
import Darwin
import Foundation

public struct Occupation: Sendable {
  /// Un chemin tenu, par quel programme.
  struct Prise: Sendable { let chemin: String, programme: String, executable: String }
  let prises: [Prise]
  /// L'heure de départ du plus ancien programme en marche, par exécutable.
  private let departs: [String: Date]
  private let ouvertes: Set<String>

  init(prises: [Prise], departs: [String: Date] = [:]) {
    self.prises = prises.sorted { $0.chemin < $1.chemin }
    self.departs = departs
    ouvertes = Set(departs.keys.flatMap(Self.apps))
  }

  /// Les apps qu'un programme en marche rend « ouvertes ». Les petits programmes qu'une app laisse derrière elle ne comptent pas : ils ne sont
  /// pas dans son dossier MacOS. Celui de Docker en contient une autre, qui compte pour les deux.
  public static func apps(_ executable: String) -> [String] {
    var trouvees: [String] = [], reste = executable.startIndex..<executable.endIndex
    while let r = executable.range(of: ".app/Contents/MacOS/", range: reste) {
      trouvees.append(executable[..<r.lowerBound] + ".app")
      reste = r.upperBound..<executable.endIndex
    }
    return trouvees
  }

  /// Les apps ouvertes en ce moment. Bien plus rapide qu'un relevé complet : de quoi suivre celles qu'on ouvre et qu'on ferme.
  public static func appsOuvertes() -> Set<String> { Set(pids().compactMap(cheminDe).flatMap(apps)) }

  /// Fait le tour des programmes : fichiers ouverts, dossier courant, exécutable, et chemins donnés dans la commande ou les variables
  /// d'environnement (un script lancé par Python ou Node n'est pas gardé ouvert, mais son chemin est là).
  public static func relever() -> Occupation {
    var prises: [Prise] = []
    var departs: [String: Date] = [:]
    for pid in pids() {
      let executable = cheminDe(pid) ?? ""
      let programme = nomDe(pid, executable)
      var chemins = ouverts(pid) + arguments(pid)
      if !executable.isEmpty { chemins.append(executable) }
      if let c = dossierCourant(pid) { chemins.append(c) }
      prises += Set(chemins).map { Prise(chemin: $0, programme: programme, executable: executable) }
      if let d = heureDeDepart(pid) { departs[executable] = min(d, departs[executable] ?? d) }
    }
    return Occupation(prises: prises, departs: departs)
  }

  /// Le programme qui tient `chemin`, ou quelque chose dedans.
  func occupant(_ chemin: String) -> Prise? {
    let dedans = chemin + "/"
    var bas = 0, haut = prises.count
    while bas < haut {
      let milieu = (bas + haut) / 2
      if prises[milieu].chemin < chemin { bas = milieu + 1 } else { haut = milieu }
    }
    // « a », « a b » puis « a/c » : ce qui est dans « a » ne suit pas forcément « a » dans l'ordre.
    while bas < prises.count, prises[bas].chemin.hasPrefix(chemin) {
      if prises[bas].chemin == chemin || prises[bas].chemin.hasPrefix(dedans) { return prises[bas] }
      bas += 1
    }
    return nil
  }

  /// Vrai si l'app est ouverte.
  public func enMarche(_ app: String) -> Bool { ouvertes.contains(app) }

  /// Le départ du plus ancien programme de cette app.
  func depart(_ app: String) -> Date? { departs.filter { $0.key.hasPrefix(app + "/Contents/MacOS/") }.values.min() }
}

private func pids() -> [pid_t] {
  var pids = [pid_t](repeating: 0, count: 16384)
  let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
  return pids.prefix(max(0, n)).filter { $0 > 0 && $0 != getpid() }
}

private func cheminDe(_ pid: pid_t) -> String? {
  var b = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
  return proc_pidpath(pid, &b, UInt32(b.count)) > 0 ? String(cString: b) : nil
}

/// Le nom de l'app quand c'en est une : « Discord » plutôt que « Discord Helper (Renderer) », « macOS » plutôt que « com.apple.WebKit.Networking ».
private func nomDe(_ pid: pid_t, _ executable: String) -> String {
  if ["/System/", "/usr/libexec/", "/usr/sbin/"].contains(where: executable.hasPrefix), !executable.hasPrefix("/System/Applications/") { return "macOS" }
  if let fin = executable.range(of: ".app/") { return ((executable[..<fin.lowerBound]) as Substring).split(separator: "/").last.map(String.init) ?? "" }
  var b = [CChar](repeating: 0, count: 256)
  return proc_name(pid, &b, UInt32(b.count)) > 0 ? String(cString: b) : (executable as NSString).lastPathComponent
}

private func texte<T>(_ valeur: T) -> String {
  withUnsafeBytes(of: valeur) { String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self)) }
}

private func ouverts(_ pid: pid_t) -> [String] {
  let pas = MemoryLayout<proc_fdinfo>.stride
  let place = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
  guard place > 0 else { return [] }
  var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(place) / pas + 16)
  let lu = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * pas))
  return fds.prefix(max(0, Int(lu)) / pas).compactMap { f in
    guard f.proc_fdtype == PROX_FDTYPE_VNODE else { return nil }
    var i = vnode_fdinfowithpath()
    guard proc_pidfdinfo(pid, f.proc_fd, PROC_PIDFDVNODEPATHINFO, &i, Int32(MemoryLayout<vnode_fdinfowithpath>.size)) > 0 else { return nil }
    return texte(i.pvip.vip_path)
  }.filter { $0.hasPrefix("/") }
}

private func dossierCourant(_ pid: pid_t) -> String? {
  var i = proc_vnodepathinfo()
  guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &i, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { return nil }
  let c = texte(i.pvi_cdir.vip_path)
  // Beaucoup de programmes restent à la racine ou dans le dossier personnel : cela ne dit rien.
  return c.count > 1 && c != NSHomeDirectory() ? c : nil
}

private func arguments(_ pid: pid_t) -> [String] {
  var mib = [CTL_KERN, KERN_PROCARGS2, pid]
  var taille = 0
  guard sysctl(&mib, 3, nil, &taille, nil, 0) == 0, taille > 4 else { return [] }
  var b = [UInt8](repeating: 0, count: taille)
  guard sysctl(&mib, 3, &b, &taille, nil, 0) == 0, taille > 4 else { return [] }
  var chemins: [String] = []
  for mot in b[4..<taille].split(separator: 0) {
    let mot = String(decoding: mot, as: UTF8.self)
    chemins.append(mot)
    // « --user-data-dir=/chemin » et « PATH=/un:/deux » tiennent aussi ces chemins.
    if let egal = mot.firstIndex(of: "=") {
      chemins += mot[mot.index(after: egal)...].split(separator: ":").map(String.init)
    }
  }
  return chemins.filter { $0.hasPrefix("/") }.map(entier)
}

/// /var et /tmp sont des liens vers /private.
private func entier(_ chemin: String) -> String {
  let c = chemin.count > 1 && chemin.hasSuffix("/") ? String(chemin.dropLast()) : chemin
  return c.hasPrefix("/var/") || c.hasPrefix("/tmp/") ? "/private" + c : c
}

private func heureDeDepart(_ pid: pid_t) -> Date? {
  var i = proc_bsdinfo()
  guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
  return Date(timeIntervalSince1970: TimeInterval(i.pbi_start_tvsec))
}
