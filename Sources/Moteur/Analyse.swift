/// Applique le catalogue à ce Mac : mesure chaque morceau, écarte ce qui sert ou ce qui vient de servir, et dit ce que rendrait un choix.
import Darwin
import Foundation

public struct Morceau: Identifiable, Sendable {
  /// Son rang dans la mesure.
  public let id: Int
  public let nom: String
  public let chemins: [String]
  public let octets: Int64
  public let fichiers: Int
  public let date: Date?
}

public struct Element: Identifiable, Sendable {
  public let id: String
  public let titre: String
  public let effet: String
  public let genre: Genre
  public let sansRisque: Bool
  public let sort: Sort
  public let morceaux: [Morceau]
  /// Ce que rend le tout. Peut dépasser la somme des morceaux, quand ils se partagent des blocs.
  public let octets: Int64
  /// Les apps à fermer avant d'y toucher, et celle qui était ouverte pendant l'analyse.
  public let apps: [Appli]
  public let ouverte: Appli?
  /// Les morceaux laissés de côté parce qu'un programme s'en sert, et lequel.
  public let laisses: Int
  public let laissesPar: String?

  public var choix: Set<Int> { Set(morceaux.map(\.id)) }
  public var fichiers: Int { morceaux.reduce(0) { $0 + $1.fichiers } }
}

public final class Resultat: @unchecked Sendable {
  public let elements: [Element]
  public let duree: TimeInterval
  let mesure: Mesure

  init(elements: [Element], duree: TimeInterval, mesure: Mesure) {
    self.elements = elements
    self.duree = duree
    self.mesure = mesure
  }

  /// Ce que rendrait la suppression de ces morceaux, blocs partagés compris.
  public func octets(_ choix: Set<Int>) -> Int64 { mesure.octets(choix) }
  public func morceaux(_ choix: Set<Int>) -> [(Element, [Morceau])] {
    elements.compactMap { e in
      let pris = e.morceaux.filter { choix.contains($0.id) }
      return pris.isEmpty ? nil : (e, pris)
    }
  }
}

public final class Analyse: @unchecked Sendable {
  private let lieux: Lieux
  private let garde: Garde
  private let arpenteur: Arpenteur
  private let chercheurs = Equipe<(String, Int)>()
  /// En dessous, une ligne n'aiderait personne.
  private let minimum: Int64
  /// Les caches d'apps plus légers que ça sont réunis en une seule ligne.
  private let petit: Int64

  public init(_ lieux: Lieux = .duMac, minimum: Int64 = 5_000_000, petit: Int64 = 100_000_000, fils: Int = 8) {
    self.lieux = lieux
    self.minimum = minimum
    self.petit = petit
    garde = Garde(lieux)
    arpenteur = Arpenteur(fils: fils)
  }

  public var avancement: Int { chercheurs.avancement + arpenteur.avancement }
  public func arreter() {
    chercheurs.arreter()
    arpenteur.arreter()
  }

  /// Bloque jusqu'à la fin : à appeler hors du fil principal.
  public func lancer() -> Resultat {
    let debut = Date()
    let occupation = Occupation.relever()
    let apps = Applications.installees(lieux.applications)
    return lancer(Catalogue(lieux: lieux, apps: apps, occupation: occupation, chercheurs: chercheurs).regles(), occupation, debut)
  }

  func lancer(_ regles: [Regle], _ occupation: Occupation, _ debut: Date = Date()) -> Resultat {
    // 1. Ce qui passe la garde, chaque chemin une seule fois : deux règles peuvent se partager les mêmes, selon leur âge.
    var rangs: [String: Int] = [:]
    var lots: [[String]] = []
    var preparees: [(regle: Regle, ouverte: Appli?, rangs: [(Int, Regle.Morceau)], laisses: Int, par: String?)] = []
    for r in regles {
      let ouverte = r.apps.first { occupation.enMarche($0.chemin) }
      var siens: [(Int, Regle.Morceau)] = [], laisses = 0, par: String?
      for m in r.morceaux where !m.chemins.contains(where: { garde.refus($0, r.sort) != nil }) {
        if ouverte == nil, let p = m.chemins.lazy.compactMap(occupation.occupant).first {
          laisses += 1
          par = par ?? p.programme
          continue
        }
        let rang = rangs[m.chemins[0]] ?? lots.count
        if rang == lots.count {
          rangs[m.chemins[0]] = rang
          lots.append(m.chemins)
        }
        siens.append((rang, m))
      }
      preparees.append((r, ouverte, siens, laisses, par))
    }

    let mesure = arpenteur.mesurer(lots)

    // 2. Chaque morceau va à la première règle qui le veut. Celle d'après n'a ni lui, ni ce qu'il contient, ni ce qui le contient.
    var pris = Pris()
    var elements = preparees.compactMap { p -> Element? in
      var siens: [Morceau] = []
      for (rang, m) in p.rangs {
        let n = mesure.lots[rang]
        let calme = p.regle.repos == 0 || (n.activite < Int64(debut.timeIntervalSince1970 - p.regle.repos * 86400) && !n.prise)
        guard calme, !(p.regle.sansDocument && n.document), n.octets > 0 || n.fichiers > 0, m.chemins.allSatisfy(pris.libre) else { continue }
        m.chemins.forEach { pris.ajouter($0) }
        siens.append(Morceau(id: rang, nom: m.nom, chemins: m.chemins, octets: n.octets, fichiers: n.fichiers, date: n.date))
      }
      return element(p.regle, siens, mesure, p.ouverte, p.laisses, p.par)
    }

    // 3. Des dizaines d'apps ont un petit cache : une ligne pour toutes.
    let petits = elements.filter { $0.genre == .app && $0.octets < petit && $0.ouverte == nil }
    elements.removeAll { $0.genre == .app && $0.octets < petit }
    if petits.count == 1 {
      elements += petits
    } else if !petits.isEmpty {
      let tous = petits.flatMap { e in
        e.morceaux.map { Morceau(id: $0.id, nom: "\(e.titre) — \($0.nom)", chemins: $0.chemins, octets: $0.octets, fichiers: $0.fichiers, date: $0.date) }
      }
      let r = Regle("cache-autres", "Petits caches de \(petits.count) apps", .app, "Se refont à mesure que tu t’en sers.", [])
      if let e = element(r, tous, mesure, nil, 0, nil) { elements.append(e) }
    }
    elements = elements.filter { $0.octets >= minimum }.sorted { $0.octets > $1.octets }
    return Resultat(elements: elements, duree: Date().timeIntervalSince(debut), mesure: mesure)
  }

  private func element(_ r: Regle, _ morceaux: [Morceau], _ mesure: Mesure, _ ouverte: Appli?, _ laisses: Int, _ par: String?) -> Element? {
    guard !morceaux.isEmpty else { return nil }
    return Element(
      id: r.id, titre: r.titre, effet: r.effet, genre: r.genre, sansRisque: r.sansRisque, sort: r.sort,
      morceaux: morceaux.sorted { $0.octets > $1.octets }, octets: mesure.octets(Set(morceaux.map(\.id))), apps: r.apps, ouverte: ouverte, laisses: laisses,
      laissesPar: par)
  }
}

/// Les chemins déjà attribués à une règle.
private struct Pris {
  private var chemins: Set<String> = []
  /// Tous les dossiers au-dessus d'un chemin pris.
  private var dessus: Set<String> = []

  func libre(_ chemin: String) -> Bool {
    if chemins.contains(chemin) || dessus.contains(chemin) { return false }
    var c = chemin as NSString
    while c.length > 1 {
      c = c.deletingLastPathComponent as NSString
      if chemins.contains(c as String) { return false }
    }
    return true
  }

  mutating func ajouter(_ chemin: String) {
    chemins.insert(chemin)
    var c = (chemin as NSString).deletingLastPathComponent
    while c.count > 1, dessus.insert(c).inserted { c = (c as NSString).deletingLastPathComponent }
  }
}
