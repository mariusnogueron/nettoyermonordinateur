/// Lit un dossier d'un seul appel, avec ce que `FileManager` ne dit pas d'un fichier APFS : sa taille privée (ce que sa suppression
/// rendrait), son numéro de clone et le nombre d'exemplaires qui partagent ses blocs.
import Darwin

struct Attributs {
  var genre: UInt32 = 0
  var inode: UInt64 = 0
  /// En secondes depuis 1970.
  var modifie: Int64 = 0
  /// La dernière fois que le fichier a bougé, renommage et copie compris : une archive ouverte aujourd'hui garde de vieilles dates.
  var change: Int64 = 0
  var drapeaux: UInt32 = 0
  var montage: UInt32 = 0
  var liens: UInt32 = 1
  var alloue: Int64 = 0
  var clone: UInt64 = 0
  var etendus: UInt64 = 0
  /// Combien de fichiers se partagent ces blocs ; 0 si on ne l'a pas demandé.
  var exemplaires: UInt32 = 0

  var estDossier: Bool { genre == VDIR.rawValue }
  /// Une prise de communication : un programme écoute au bout, ou écoutait.
  var estPrise: Bool { genre == VSOCK.rawValue }
  /// Un autre disque est branché ici, ou le sera dès qu'on l'ouvre : ce n'est plus de la place de ce disque.
  var estMontage: Bool { montage & UInt32(DIR_MNTSTATUS_MNTPOINT | DIR_MNTSTATUS_TRIGGER) != 0 }
  /// Le contenu est resté dans le nuage : le lire le téléchargerait.
  var estDansLeNuage: Bool { drapeaux & UInt32(SF_DATALESS) != 0 }
  var partageTout: Bool { etendus & UInt64(EF_SHARES_ALL_BLOCKS) != 0 }
  /// Tous ses blocs sont aussi ceux d'un autre fichier : le supprimer seul ne rend rien.
  var estClone: Bool { partageTout && exemplaires > 1 }
  /// Un clone modifié depuis : il n'a en propre que ce qui a changé.
  var estClonePartiel: Bool { etendus & UInt64(EF_MAY_SHARE_BLOCKS) != 0 && !estClone }
}

/// Ce qu'on demande au disque. Sur des millions de fichiers, chaque attribut se paie. La taille privée n'y est jamais : elle double le temps
/// de lecture, et seuls les clones partiels en ont besoin (`taillePrivee`).
enum Demande {
  /// Tout, sauf le nombre d'exemplaires : là où rien n'est cloné, il coûte un dixième du temps pour ne rien apprendre.
  case tailles
  case exemplaires
}

private func demande(_ quoi: Demande, plusieurs: Bool) -> attrlist {
  var a = attrlist()
  a.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
  a.commonattr =
    ATTR_CMN_RETURNED_ATTRS | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_MODTIME)
    | attrgroup_t(ATTR_CMN_CHGTIME) | attrgroup_t(ATTR_CMN_FLAGS) | attrgroup_t(ATTR_CMN_FILEID) | (plusieurs ? attrgroup_t(ATTR_CMN_ERROR) : 0)
  a.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
  a.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
  a.forkattr = attrgroup_t(ATTR_CMNEXT_CLONEID) | attrgroup_t(ATTR_CMNEXT_EXT_FLAGS) | (quoi == .exemplaires ? attrgroup_t(ATTR_CMNEXT_CLONE_REFCNT) : 0)
  return a
}

/// Donne à `traite` chaque élément du dossier ouvert `fd`, sans suivre les liens, tant qu'il répond oui. Renvoie 0, ou l'erreur qui a arrêté
/// la lecture.
func lireDossier(_ fd: Int32, _ tampon: UnsafeMutableRawBufferPointer, _ quoi: Demande, _ traite: (UnsafePointer<CChar>, Attributs) -> Bool) -> Int32 {
  var voulu = demande(quoi, plusieurs: true)
  while true {
    let n = getattrlistbulk(fd, &voulu, tampon.baseAddress!, tampon.count, UInt64(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW))
    if n < 0 {
      if errno == EINTR { continue }
      return errno
    }
    if n == 0 { return 0 }
    var debut = UnsafeRawPointer(tampon.baseAddress!)
    for _ in 0..<n {
      let longueur = Int(debut.loadUnaligned(as: UInt32.self))
      if !lireElement(debut + 4, traite) { return 0 }
      debut += longueur
    }
  }
}

/// Le nom de chaque élément du dossier ouvert `fd`, et s'il est lui-même un dossier. Les noms sont rangés à part : sans la taille ni les dates,
/// le disque n'a pas à ouvrir la fiche de chaque fichier, et répond trois fois plus vite que `lireDossier`.
func lireNoms(_ fd: Int32, _ traite: (String, _ dossier: Bool) -> Void) {
  guard let d = fdopendir(dup(fd)) else { return }
  defer { closedir(d) }
  while let e = readdir(d) {
    let nom = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) } }
    if nom != "." && nom != ".." { traite(nom, e.pointee.d_type == DT_DIR || e.pointee.d_type == DT_UNKNOWN) }
  }
}

/// Les attributs se suivent dans un ordre fixe ; ceux que le disque n'a pas su donner manquent, et `rendu` le dit.
private func lireElement(_ debut: UnsafeRawPointer, _ traite: (UnsafePointer<CChar>, Attributs) -> Bool) -> Bool {
  var p = debut
  func suivant<T>(_ type: T.Type) -> T {
    defer { p += MemoryLayout<T>.size }
    return p.loadUnaligned(as: type)
  }
  let rendu = suivant(attribute_set_t.self)
  func a(_ groupe: attrgroup_t, _ attribut: Int32) -> Bool { groupe & attrgroup_t(attribut) != 0 }

  if a(rendu.commonattr, ATTR_CMN_ERROR), suivant(UInt32.self) != 0 { return true }
  guard a(rendu.commonattr, ATTR_CMN_NAME) else { return true }
  let nom = (p + Int(p.loadUnaligned(as: attrreference_t.self).attr_dataoffset)).assumingMemoryBound(to: CChar.self)
  p += MemoryLayout<attrreference_t>.size

  var f = Attributs()
  if a(rendu.commonattr, ATTR_CMN_OBJTYPE) { f.genre = suivant(UInt32.self) }
  if a(rendu.commonattr, ATTR_CMN_MODTIME) { f.modifie = Int64(suivant(timespec.self).tv_sec) }
  if a(rendu.commonattr, ATTR_CMN_CHGTIME) { f.change = Int64(suivant(timespec.self).tv_sec) }
  if a(rendu.commonattr, ATTR_CMN_FLAGS) { f.drapeaux = suivant(UInt32.self) }
  if a(rendu.commonattr, ATTR_CMN_FILEID) { f.inode = suivant(UInt64.self) }
  if a(rendu.dirattr, ATTR_DIR_MOUNTSTATUS) { f.montage = suivant(UInt32.self) }
  if a(rendu.fileattr, ATTR_FILE_LINKCOUNT) { f.liens = suivant(UInt32.self) }
  if a(rendu.fileattr, ATTR_FILE_ALLOCSIZE) { f.alloue = suivant(Int64.self) }
  if a(rendu.forkattr, ATTR_CMNEXT_CLONEID) { f.clone = suivant(UInt64.self) }
  if a(rendu.forkattr, ATTR_CMNEXT_EXT_FLAGS) { f.etendus = suivant(UInt64.self) }
  if a(rendu.forkattr, ATTR_CMNEXT_CLONE_REFCNT) { f.exemplaires = suivant(UInt32.self) }
  return traite(nom, f)
}

/// Les attributs d'un seul fichier, ou rien s'il a disparu.
func attributs(_ chemin: String) -> Attributs? {
  var voulu = demande(.exemplaires, plusieurs: false)
  return withUnsafeTemporaryAllocation(byteCount: 4096, alignment: 16) { tampon in
    guard getattrlist(chemin, &voulu, tampon.baseAddress!, tampon.count, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)) == 0 else { return nil }
    var trouve: Attributs?
    _ = lireElement(UnsafeRawPointer(tampon.baseAddress!) + 4) { _, f in
      trouve = f
      return true
    }
    return trouve
  }
}

/// Ce que rendrait la suppression d'un clone partiel : les blocs qu'il ne partage avec personne.
///
/// Presque toujours sa taille entière, et pourtant il faut demander : un clone raccourci n'a plus qu'un bloc, et ce bloc est à un autre.
func taillePrivee(_ dossier: Int32, _ nom: UnsafePointer<CChar>) -> Int64? { attributEtendu(ATTR_CMNEXT_PRIVATESIZE, dossier, nom) }

/// Combien de fichiers se partagent les blocs de celui-ci.
func nombreDExemplaires(_ dossier: Int32, _ nom: UnsafePointer<CChar>) -> UInt32? { attributEtendu(ATTR_CMNEXT_CLONE_REFCNT, dossier, nom) }

private func attributEtendu<T: FixedWidthInteger>(_ attribut: Int32, _ dossier: Int32, _ nom: UnsafePointer<CChar>) -> T? {
  var voulu = attrlist()
  voulu.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
  voulu.forkattr = attrgroup_t(attribut)
  return withUnsafeTemporaryAllocation(byteCount: 16, alignment: 8) { rendu in
    let options = UInt(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW), attendu = 4 + MemoryLayout<T>.size
    guard getattrlistat(dossier, nom, &voulu, rendu.baseAddress!, rendu.count, options) == 0, rendu.load(as: UInt32.self) == attendu else { return nil }
    return rendu.loadUnaligned(fromByteOffset: 4, as: T.self)
  }
}

/// Ce que l'on fait soi-même dans une app : scènes, montages, dessins, musiques, textes, tableaux.
private let documents: Set<String> = [
  "blend", "blend1", "c4d", "ma", "mb", "max", "hip", "hiplc", "ztl", "spp", "skp", "3dm", "f3d", "dwg", "unity", "toe", "psd", "psb", "ai", "indd", "idml", "kra",
  "xcf", "afdesign", "afphoto", "afpub", "sketch", "fig", "aep", "aepx", "prproj", "drp", "fcpbundle", "als", "rpp", "logicx", "band", "doc", "docx", "odt", "rtf",
  "rtfd", "pages", "xls", "xlsx", "ods", "numbers", "ppt", "pptx", "odp", "key",
]

func estUnDocument(_ nom: UnsafePointer<CChar>) -> Bool {
  guard let point = strrchr(nom, 0x2E), strlen(point) <= 10 else { return false }
  return documents.contains(String(cString: point + 1).lowercased())
}
