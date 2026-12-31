/// Le disque entier, mesuré une fois : la carte et la liste des gros fichiers en sortent toutes les deux.
import CoreServices
import Darwin
import Foundation

public struct GrosFichier: Identifiable, Sendable {
  public enum Famille: String, CaseIterable, Sendable {
    case video = "Vidéo", image = "Image", son = "Son", archive = "Archive", disque = "Image disque", projet = "Projet", modele = "Modèle d’IA",
      machine = "Machine virtuelle", app = "App", autre = "Autre"
  }

  public let chemin: String
  public let octets: Int64
  public let modifie: Date?
  /// La dernière fois que tu l'as ouvert, quand macOS l'a noté.
  public let ouvert: Date?
  public let famille: Famille
  /// Le dossier synchronisé où il est, s'il y en a un.
  public let synchronise: Bool
  /// Où le supprimer, quand ce n'est pas d'ici.
  public let refus: String?

  public var id: String { chemin }
  public var nom: String { (chemin as NSString).lastPathComponent }
  public var dossier: String { (chemin as NSString).deletingLastPathComponent }
  public var date: Date? { [ouvert, modifie].compactMap { $0 }.max() }
}

public final class Exploration: @unchecked Sendable {
  private let lieux: Lieux
  private let arpenteur: Arpenteur

  /// Un dossier ou un fichier plus léger que `minimum` n'est pas gardé à part.
  public init(_ lieux: Lieux = .duMac, minimum: Int64 = 20_000_000) {
    self.lieux = lieux
    arpenteur = Arpenteur(seuil: minimum, elagage: minimum, fils: 8)
  }

  public var avancement: Int { arpenteur.avancement }
  public func arreter() { arpenteur.arreter() }

  /// Le nombre d'éléments du disque : de quoi savoir où on en est.
  public var elements: Int {
    var s = statfs()
    return statfs(lieux.volume, &s) == 0 ? Int(s.f_files - s.f_ffree) : 0
  }

  /// Bloque jusqu'à la fin : à appeler hors du fil principal.
  public func lancer() -> Mesure { arpenteur.mesurer([[lieux.volume]]) }

  /// Le chemin tel que tu le connais : le volume des données se montre à la racine.
  public static func chemin(_ n: Noeud) -> String {
    let c = n.chemin, volume = Lieux.duMac.volume
    guard c.hasPrefix(volume) else { return c }
    return c == volume ? "/" : String(c.dropFirst(volume.count))
  }

  /// Les fichiers et les paquets (une photothèque, une machine virtuelle : un seul objet dans le Finder) d'au moins `seuil`.
  public static func grosFichiers(_ racine: Noeud, _ lieux: Lieux = .duMac, seuil: Int64 = 100_000_000) -> [GrosFichier] {
    let garde = Garde(lieux), bibliotheque = lieux.chezMoi("Library/")
    // Ceux-là sont l'affaire de Nettoyage et d'Applications.
    let ailleurs = ["Library/Caches", "Library/Unity", "Library/Containers/com.docker.docker", "Library/Application Support/Google/GoogleUpdater", ".cache", ".npm", ".Trash", ".bun", ".local"].map { lieux.chezMoi($0) + "/" }
    var trouves: [(noeud: Noeud, chemin: String, fin: String)] = []
    func chercher(_ n: Noeud, _ chemin: String) {
      guard n.octets >= seuil, (lieux.maison + "/").hasPrefix(chemin == "/" ? "/" : chemin + "/") || chemin.hasPrefix(lieux.maison + "/"),
        !ailleurs.contains(where: { (chemin + "/").hasPrefix($0) })
      else { return }
      // « Containers/com.utmapp.UTM » finit comme une machine virtuelle, mais c'est le dossier de toute une app.
      let fin = (n.nom as NSString).pathExtension.lowercased()
      if n.estDossier, !paquets.contains(fin) || (chemin as NSString).deletingLastPathComponent.hasSuffix("/Containers") {
        for e in n.enfants { chercher(e, chemin == "/" ? "/" + e.nom : chemin + "/" + e.nom) }
        return
      }
      trouves.append((n, chemin, fin))
    }
    chercher(racine, Self.chemin(racine))
    // Pour chacun, il faut encore demander à la garde et à Spotlight.
    return enParallele(trouves) { n, chemin, fin -> GrosFichier? in
      let refus = garde.refus(chemin, .corbeille)
      if let refus, !Garde.conseils.contains(refus) { return nil }
      // Une app rangée dans la Bibliothèque est un morceau d'une autre.
      if fin == "app", refus == nil, chemin.hasPrefix(bibliotheque) { return nil }
      return GrosFichier(
        chemin: chemin, octets: n.octets, modifie: n.date, ouvert: derniereOuverture(chemin), famille: famille(n.nom), synchronise: estSynchronise(chemin),
        refus: refus)
    }.compactMap { $0 }.sorted { $0.octets > $1.octets }
  }

  private static let paquets: Set<String> = [
    "app", "photoslibrary", "lrlibrary", "lrdata", "utm", "fcpbundle", "bundle", "tvlibrary", "musiclibrary", "sparsebundle", "band", "logicx",
    "imovielibrary", "theater", "rtfd", "pages", "numbers", "key", "pvm", "vmwarevm", "xcarchive", "framework",
  ]

  static func famille(_ nom: String) -> GrosFichier.Famille {
    switch (nom as NSString).pathExtension.lowercased() {
    case "mov", "mp4", "m4v", "mkv", "avi", "webm", "mxf", "braw", "r3d", "mts": .video
    case "png", "jpg", "jpeg", "heic", "tif", "tiff", "exr", "hdr", "dng", "arw", "cr3", "nef", "photoslibrary", "lrdata", "lrlibrary": .image
    case "wav", "aif", "aiff", "mp3", "flac", "m4a", "caf": .son
    case "zip", "rar", "7z", "tar", "gz", "tgz", "xz", "bz2", "zst": .archive
    case "dmg", "iso", "pkg", "xip", "img", "sparseimage", "sparsebundle": .disque
    case "blend", "blend1", "aep", "aepx", "prproj", "psd", "psb", "c4d", "toe", "fcpbundle", "logicx", "als", "flp", "abc", "vdb", "fbx", "usdc", "usdz", "ai": .projet
    case "safetensors", "gguf", "ggml", "onnx", "pt", "pth", "ckpt", "npz", "bin": .modele
    case "utm", "qcow2", "vmdk", "vdi", "raw", "pvm": .machine
    case "app": .app
    default: .autre
    }
  }

}

/// Ce que Spotlight a noté.
private func derniereOuverture(_ chemin: String) -> Date? {
  MDItemCreate(nil, chemin as CFString).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
}

/// Vrai si Syncthing tient ce dossier : supprimé ici, supprimé aussi à l'autre bout.
public func estSynchronise(_ chemin: String) -> Bool {
  var d = (chemin as NSString).deletingLastPathComponent
  while d.count > 1 {
    if access(d + "/.stfolder", F_OK) == 0 { return true }
    d = (d as NSString).deletingLastPathComponent
  }
  return false
}

/// Une app et ce qu'elle a laissé dans la Bibliothèque, mesurés ensemble.
public struct AppMesuree: Identifiable, Sendable {
  public struct Reste: Identifiable, Sendable {
    public let chemin: String
    public let octets: Int64
    public var id: String { chemin }
  }
  public let app: Appli
  public let octets: Int64
  public let restes: [Reste]
  /// La dernière fois que tu l'as ouverte, quand macOS l'a noté.
  public let ouverte: Date?

  public var id: String { app.id }
  public var total: Int64 { octets + restes.reduce(0) { $0 + $1.octets } }
}

public final class Inventaire: @unchecked Sendable {
  private let arpenteur = Arpenteur(fils: 8)
  public init() {}
  public var avancement: Int { arpenteur.avancement }

  /// Mesure toutes les apps installées et leurs restes. Bloque jusqu'à la fin : à appeler hors du fil principal.
  public func lancer(_ lieux: Lieux = .duMac) -> [AppMesuree] {
    let apps = Applications.installees(lieux.applications)
    // Les apps d'un même dossier partent ensemble : une seule ligne, au nom de la principale.
    let gardees = Dictionary(grouping: apps.toutes.filter { !$0.identifiant.hasPrefix("com.apple.") }, by: \.racine).values
      .map { ensemble in ensemble.first(where: \.donneSonNom) ?? ensemble[0] }
    let restes = apps.restes(de: gardees, lieux), ouvertures = enParallele(gardees) { derniereOuverture($0.chemin) }
    let mesure = arpenteur.mesurer(gardees.map { [$0.racine] } + restes.flatMap { $0.map { [$0] } })
    var rang = gardees.count
    return zip(gardees, restes).enumerated().map { i, couple in
      let (app, siens) = couple
      let mesures = siens.map { chemin in
        defer { rang += 1 }
        return AppMesuree.Reste(chemin: chemin, octets: mesure.lots[rang].octets)
      }
      return AppMesuree(
        app: app, octets: mesure.lots[i].octets, restes: mesures.sorted { $0.octets > $1.octets }, ouverte: ouvertures[i])
    }.sorted { $0.total > $1.total }
  }
}
