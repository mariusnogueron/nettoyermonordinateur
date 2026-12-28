/// Le disque vu d'en haut : chaque dossier a la surface de ce que sa suppression rendrait. On entre en cliquant, on remonte par le fil.
import Moteur
import SwiftUI

struct Carte: View {
  @Bindable var atelier: Atelier
  @State private var survole: ObjectIdentifier?

  var body: some View {
    VStack(spacing: 0) {
      EnTete(disque: atelier.disque, vise: atelier.fouille == .faite && atelier.ici?.parent != nil ? atelier.ici!.octets : 0, gain: false, texte: texte) {
        switch atelier.fouille {
        case .repos: EmptyView()
        case .encours: Button("Arrêter") { atelier.arreterLaFouille() }.buttonStyle(BoutonDiscret()).keyboardShortcut(.cancelAction)
        case .faite:
          Button("Relire le disque", systemImage: "arrow.clockwise") { atelier.fouiller() }.labelStyle(.iconOnly).buttonStyle(BoutonDiscret()).keyboardShortcut("r")
            .help("Relire le disque")
        }
      }
      switch atelier.fouille {
      case .repos where !atelier.acces: DemandeDAcces(raison: "Pour lire le disque entier\u{A0}: tes documents, tes téléchargements, tes photos.")
      case .repos:
        Message(
          symbole: "square.split.2x2", titre: "Où va la place\u{A0}?",
          texte: "Le disque entier, dossier par dossier, à l’échelle. La lecture prend une à deux minutes, et sert aussi aux gros fichiers."
        ) { Button("Lire le disque") { atelier.fouiller() }.buttonStyle(BoutonPrincipal()).keyboardShortcut(.defaultAction) }
      case .encours(let vus, let sur): Avancement(part: sur > 0 ? min(0.99, Double(vus) / Double(sur)) : nil, texte: "Lecture du disque entier…")
      case .faite: if let ici = atelier.ici { plan(ici) }
      }
    }
    .background(Color.fond)
  }

  private var texte: String {
    switch atelier.fouille {
    case .repos: return "Rien ne se supprime sans toi."
    case .encours(let vus, let sur): return "\(vus.enFrancais) éléments lus sur \(max(vus, sur).enFrancais)"
    case .faite:
      guard let ici = atelier.ici else { return "" }
      return ici.parent == nil ? "\(ici.octets.enOctets) lus, sur \((atelier.disque.total - atelier.disque.libre).enOctets) occupés" : "\(ici.nom)\u{A0}: \(ici.octets.enOctets)"
    }
  }

  private func nom(_ n: Noeud) -> String { n.parent == nil ? "Tout le disque" : n.nom }

  private func plan(_ ici: Noeud) -> some View {
    VStack(spacing: 0) {
      fil(ici)
      HStack(spacing: Pas.l) {
        liste(ici).frame(width: 280)
        Tuiles(noeud: ici, retouches: atelier.retouches, survole: $survole, entrer: { atelier.ici = $0.utile }, menu: menu)
      }
      .padding([.horizontal, .bottom], Pas.xl)
    }
  }

  private func fil(_ ici: Noeud) -> some View {
    let chemin = Array(sequence(first: ici, next: \.parent)).reversed()
    return HStack(spacing: Pas.xs) {
      Button("Remonter", systemImage: "chevron.up") { atelier.ici = chemin.dropLast().last { $0.utile === $0 } ?? chemin.first }
        .labelStyle(.iconOnly).buttonStyle(BoutonDiscret()).disabled(ici.parent == nil).keyboardShortcut(.upArrow, modifiers: .command).help("Remonter (⌘↑)")
        .padding(.trailing, Pas.s)
      ForEach(Array(chemin), id: \.chemin) { n in
        if n !== chemin.first { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.encre2) }
        Button(nom(n)) { atelier.ici = n }.buttonStyle(.plain).font(n === ici ? .ligne : .corps).foregroundStyle(n === ici ? Color.encre : .encre2)
          .lineLimit(1).truncationMode(.middle).layoutPriority(n === ici ? 1 : 0)
      }
      Spacer()
    }
    .padding(.horizontal, Pas.xl)
    .padding(.vertical, Pas.m)
  }

  private func liste(_ ici: Noeud) -> some View {
    let reste = ici.octets - ici.enfants.reduce(0) { $0 + $1.octets }
    return ScrollView {
      LazyVStack(spacing: 0) {
        ForEach(ici.enfants, id: \.chemin) { e in
          LigneDossier(noeud: e, total: ici.octets, survole: survole == ObjectIdentifier(e), entrer: { if e.estDossier, !e.enfants.isEmpty { atelier.ici = e.utile } }, menu: { menu(e) })
            .onHover { survole = $0 ? ObjectIdentifier(e) : nil }
            .contextMenu { menu(e) }
        }
        if reste > 0 {
          autre("Petits fichiers, copies communes", reste).help("Ce qui pèse moins de 20\u{A0}Mo, et les fichiers dont plusieurs de ces dossiers se partagent la place.")
        }
        if ici.parent == nil {
          autre("macOS et dossiers protégés", max(0, atelier.disque.total - atelier.disque.libre - ici.octets)).help("Ce qui occupe le disque sans pouvoir être lu.")
        }
        if ici.refuses > 0 {
          Text("\(ici.refuses.enFrancais) dossiers protégés n’ont pas pu être lus.").font(.petit).foregroundStyle(Color.encre2)
            .frame(maxWidth: .infinity, alignment: .leading).padding(Pas.s)
        }
      }
    }
  }

  private func autre(_ nom: String, _ octets: Int64) -> some View {
    HStack {
      Text(nom)
      Spacer()
      Text(octets.enOctets).font(.chiffres)
    }
    .font(.corps).foregroundStyle(Color.encre2).padding(.leading, Pas.s).padding(.trailing, Pas.s + 24).frame(minHeight: 32)
  }

  @ViewBuilder private func menu(_ e: Noeud) -> some View {
    let chemin = Exploration.chemin(e)
    let refus = Garde(atelier.lieux).refus(chemin, .corbeille)
    Button("Montrer dans le Finder") { montrerDansLeFinder(chemin) }
    Divider()
    if let refus {
      Text(refus)
    } else {
      if estSynchronise(chemin) { Text("Synchronisé par Syncthing\u{A0}: il partira aussi de tes autres appareils.") }
      Button("Mettre à la corbeille, \(e.octets.enOctets)", role: .destructive) { Task { _ = await atelier.jeter(e.nom, [chemin], octets: e.octets) } }
    }
  }
}

private struct LigneDossier<Choix: View>: View {
  let noeud: Noeud
  let total: Int64
  let survole: Bool
  let entrer: () -> Void
  @ViewBuilder let menu: () -> Choix

  var body: some View {
    HStack(spacing: 0) {
      ligne
      Menu(content: menu) { Image(systemName: "ellipsis").font(.corps).frame(width: 24, height: 24).contentShape(.rect) }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().foregroundStyle(Color.encre2)
        .accessibilityLabel("Que faire de \(noeud.nom)").help("Finder, corbeille")
    }
    .background(survole ? Color.survol : .clear, in: .rect(cornerRadius: 6))
  }

  private var ligne: some View {
    Button(action: entrer) {
      VStack(spacing: Pas.xs) {
        HStack(spacing: Pas.s) {
          Image(systemName: noeud.estDossier ? "folder" : "doc").font(.system(size: 12)).foregroundStyle(Color.encre2).frame(width: 16)
          Text(noeud.nom).font(.corps).lineLimit(1).truncationMode(.middle)
          Spacer(minLength: Pas.s)
          Text(noeud.octets.enOctets).font(.chiffres)
        }
        GeometryReader { g in
          RoundedRectangle(cornerRadius: 2).fill(survole ? Color.libre : .plein.opacity(0.45))
            .frame(width: max(2, g.size.width * CGFloat(Double(noeud.octets) / Double(max(1, total)))))
        }
        .frame(height: 3)
      }
      .padding(.horizontal, Pas.s)
      .frame(minHeight: 40)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .foregroundStyle(Color.encre)
    .help(noeud.nom)
  }
}

/// Une tuile par enfant, à l'échelle.
private struct Tuiles<Choix: View>: View {
  let noeud: Noeud
  /// Un nœud change sans prévenir : ce compteur dit quand redessiner.
  let retouches: Int
  @Binding var survole: ObjectIdentifier?
  let entrer: (Noeud) -> Void
  @ViewBuilder let menu: (Noeud) -> Choix

  var body: some View {
    GeometryReader { g in
      ZStack(alignment: .topLeading) {
        ForEach(carreler(noeud.enfants, CGRect(origin: .zero, size: g.size)).filter { $0.1.width > 4 && $0.1.height > 4 }, id: \.0.chemin) { n, r in
          Button { if n.estDossier, !n.enfants.isEmpty { entrer(n) } } label: { Tuile(noeud: n, octets: n.octets, visee: survole == ObjectIdentifier(n)) }
            .buttonStyle(.plain)
            .frame(width: r.width - 2, height: r.height - 2)
            .offset(x: r.minX + 1, y: r.minY + 1)
            .onHover { survole = $0 ? ObjectIdentifier(n) : nil }
            .contextMenu { menu(n) }
            .help("\(n.nom), \(n.octets.enOctets)")
        }
      }
      .accessibilityHidden(true)  // La liste d'à côté dit la même chose.
    }
    .overlay { if noeud.enfants.isEmpty { Text("Rien de plus de 20\u{A0}Mo ici.").font(.corps).foregroundStyle(Color.encre2) } }
  }
}

/// Un dossier, et en filigrane ce qu'il contient.
private struct Tuile: View {
  let noeud: Noeud
  let octets: Int64
  let visee: Bool

  var body: some View {
    Canvas { ctx, taille in
      let cadre = CGRect(origin: .zero, size: taille)
      let forme = Path(roundedRect: cadre.insetBy(dx: 0.5, dy: 0.5), cornerRadius: min(4, cadre.width / 4, cadre.height / 4))
      ctx.fill(forme, with: .color(visee ? .libreLeger : .survol))
      if cadre.width > 40, cadre.height > 48 {
        let dedans = CGRect(x: 4, y: 34, width: cadre.width - 8, height: cadre.height - 38)
        for (d, s) in carreler(noeud.utile.enfants, dedans, sur: octets) where s.width > 3 && s.height > 3 {
          ctx.fill(Path(roundedRect: s.insetBy(dx: 1, dy: 1), cornerRadius: 2), with: .color((visee ? Color.libre : .plein).opacity(0.16)))
          if s.width > 60, s.height > 24 {
            let place = CGRect(x: s.minX + 6, y: s.minY + 4, width: s.width - 12, height: 14)
            ctx.draw(ctx.resolve(court(d.nom, .petit, place.width, ctx)), in: place)
          }
        }
      }
      ctx.stroke(forme, with: .color(visee ? .libre : .filet), lineWidth: visee ? 2 : 1)
      if cadre.width > 56, cadre.height > 30 {
        let place = CGRect(x: 6, y: 4, width: cadre.width - 12, height: 14)
        ctx.draw(ctx.resolve(court(noeud.nom, .petit.weight(.semibold), place.width, ctx)), in: place)
        ctx.draw(ctx.resolve(Text(octets.enOctets).font(.petitsChiffres).foregroundStyle(Color.encre2)), in: place.offsetBy(dx: 0, dy: 14))
      }
    }
  }

  /// Le nom, coupé s'il déborde : un `Canvas` ne met pas de points de suspension.
  private func court(_ nom: String, _ police: Font, _ large: CGFloat, _ ctx: GraphicsContext) -> Text {
    func texte(_ s: String) -> Text { Text(s).font(police).foregroundStyle(Color.encre) }
    func tient(_ s: String) -> Bool { ctx.resolve(texte(s)).measure(in: CGSize(width: 2000, height: 20)).width <= large }
    if tient(nom) { return texte(nom) }
    // Le plus long début qui tient, trouvé en coupant l'écart en deux.
    var bas = 0, haut = nom.count
    while bas < haut - 1 {
      let milieu = (bas + haut) / 2
      if tient(nom.prefix(milieu) + "…") { bas = milieu } else { haut = milieu }
    }
    return texte(nom.prefix(bas) + "…")
  }
}

/// Des tuiles aussi carrées que possible (Bruls, Huizing et van Wijk) : on remplit le petit côté tant que ça les arrange.
private func carreler(_ noeuds: [Noeud], _ cadre: CGRect, sur: Int64? = nil) -> [(Noeud, CGRect)] {
  let total = Double(sur ?? noeuds.reduce(0) { $0 + $1.octets })
  guard total > 0, cadre.width > 0, cadre.height > 0 else { return [] }
  let echelle = Double(cadre.width * cadre.height) / total
  var reste = cadre, sortie: [(Noeud, CGRect)] = [], i = 0
  while i < noeuds.count {
    let cote = Double(min(reste.width, reste.height))
    guard cote > 1 else { break }
    var fin = i, somme = 0.0, pire = Double.infinity
    while fin < noeuds.count {
      let s = somme + Double(noeuds[fin].octets) * echelle
      let grand = Double(noeuds[i].octets) * echelle, petit = Double(noeuds[fin].octets) * echelle
      let rapport = max(cote * cote * grand / (s * s), s * s / (cote * cote * max(petit, 0.0001)))
      if rapport > pire { break }
      (pire, somme, fin) = (rapport, s, fin + 1)
    }
    let epaisseur = CGFloat(somme / cote), debout = reste.width >= reste.height
    var ou = CGFloat(0)
    for n in noeuds[i..<fin] {
      let long = CGFloat(Double(n.octets) * echelle) / max(epaisseur, 0.0001)
      sortie.append(
        (n, debout ? CGRect(x: reste.minX, y: reste.minY + ou, width: epaisseur, height: long) : CGRect(x: reste.minX + ou, y: reste.minY, width: long, height: epaisseur)))
      ou += long
    }
    if debout { reste.origin.x += epaisseur; reste.size.width -= epaisseur } else { reste.origin.y += epaisseur; reste.size.height -= epaisseur }
    i = fin
  }
  return sortie
}
