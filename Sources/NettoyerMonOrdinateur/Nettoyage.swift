/// L'écran principal : ce qui se supprime sans risque, déjà coché, puis ce qui demande ton avis.
import Moteur
import SwiftUI

struct Nettoyage: View {
  @Bindable var atelier: Atelier
  @State private var confirmer = false

  var body: some View {
    VStack(spacing: 0) {
      EnTete(disque: atelier.disque, vise: visee, texte: texte) { action }
      contenu
    }
    .background(Color.fond)
    .onAppear { if atelier.etape == .repos { atelier.analyser() } }
    .sheet(isPresented: $confirmer) {
      Confirmation(panier: atelier.panier, gain: atelier.gain) {
        confirmer = false
        atelier.nettoyer()
      } annuler: {
        confirmer = false
      }
    }
  }

  private var visee: Int64 {
    if case .choix = atelier.etape { return atelier.gain }
    return 0
  }

  private var texte: String {
    switch atelier.etape {
    case .repos: "L’analyse ne fait que lire : rien ne se supprime sans toi."
    case .analyse(let vus, _): "\(vus.enFrancais) éléments lus. Rien ne se supprime sans toi."
    case .choix:
      atelier.gain > 0
        ? "\((atelier.disque.libre + atelier.gain).enOctets) après ce nettoyage"
        : atelier.elements.isEmpty ? "Analyse terminée" : "Coche ce que tu veux supprimer."
    case .nettoyage(let faits, let sur): "\(faits.enFrancais) fichiers supprimés sur \(max(faits, sur).enFrancais)"
    case .fini: "Nettoyage terminé"
    }
  }

  @ViewBuilder private var action: some View {
    switch atelier.etape {
    case .repos: Button("Analyser") { atelier.analyser() }.buttonStyle(BoutonPrincipal()).keyboardShortcut("r")
    case .analyse: Button("Arrêter") { atelier.arreterLAnalyse() }.buttonStyle(BoutonDiscret()).keyboardShortcut(.cancelAction)
    case .choix:
      HStack(spacing: Pas.s) {
        Button("Relancer l’analyse", systemImage: "arrow.clockwise") { atelier.analyser() }
          .labelStyle(.iconOnly).buttonStyle(BoutonDiscret()).keyboardShortcut("r").help("Relancer l’analyse")
        Button(atelier.gain > 0 ? "Nettoyer \(atelier.gain.enOctets)" : "Nettoyer") { confirmer = true }
          .buttonStyle(BoutonPrincipal()).disabled(atelier.choix.isEmpty).keyboardShortcut(.defaultAction)
      }
    case .nettoyage: Button("Arrêter") { atelier.arreterLeNettoyage() }.buttonStyle(BoutonDiscret()).keyboardShortcut(.cancelAction)
    case .fini: Button("Voir ce qui reste") { atelier.continuer() }.buttonStyle(BoutonPrincipal()).keyboardShortcut(.defaultAction)
    }
  }

  @ViewBuilder private var contenu: some View {
    switch atelier.etape {
    case .repos: Message(symbole: "sparkles", titre: "Prêt à analyser", texte: "Caches, fichiers temporaires, anciennes versions\u{A0}: l’analyse dure moins d’une minute.")
    case .analyse(let vus, let sur): Avancement(part: sur > 0 ? min(0.98, Double(vus) / Double(sur)) : nil, texte: "Lecture des caches et des fichiers temporaires…")
    case .nettoyage(let faits, let sur): Avancement(part: sur > 0 ? min(1, Double(faits) / Double(sur)) : nil, texte: "Suppression en cours…")
    case .fini: Bilan(atelier: atelier)
    case .choix where atelier.elements.isEmpty:
      VStack(spacing: 0) {
        if !atelier.acces { BandeauAcces().padding(Pas.xl) }
        Message(
          symbole: "checkmark.circle", titre: "Rien à nettoyer", texte: "Pour gagner encore de la place, regarde tes plus gros fichiers et les apps que tu n’ouvres plus."
        ) {
          HStack(spacing: Pas.s) {
            Button("Gros fichiers") { atelier.ecran = .fichiers }
            Button("Applications") { atelier.ecran = .applications }
          }
          .buttonStyle(BoutonDiscret())
        }
      }
    case .choix: liste
    }
  }

  private var liste: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: Pas.xl) {
        if !atelier.acces { BandeauAcces() }
        Groupe(
          atelier: atelier, titre: "Sans risque", texte: "Tout se refait tout seul.",
          elements: atelier.elements.filter(\.sansRisque))
        Groupe(
          atelier: atelier, titre: "À vérifier", texte: "Lis chaque ligne avant de cocher.",
          elements: atelier.elements.filter { !$0.sansRisque })
      }
      .padding(Pas.xl)
    }
  }
}

private struct Groupe: View {
  let atelier: Atelier
  let titre: String
  let texte: String
  let elements: [Element]

  var body: some View {
    if !elements.isEmpty {
      let ids = elements.filter { !atelier.bloque($0) }.reduce(into: Set<Int>()) { $0.formUnion($1.choix) }
      VStack(alignment: .leading, spacing: Pas.s) {
        HStack(spacing: Pas.s) {
          Coche(etat: atelier.etat(ids), libelle: "Tout choisir\u{A0}: \(titre)", active: !ids.isEmpty) { atelier.basculer(ids) }
          Text(titre).font(.section)
          Text(texte).font(.corps).foregroundStyle(Color.encre2)
          Spacer()
          Text((atelier.resultat?.octets(ids) ?? 0).enOctets).font(.section.monospacedDigit())
        }
        .padding(.horizontal, Pas.m)
        VStack(spacing: 0) {
          ForEach(elements) { e in
            LigneElement(atelier: atelier, element: e)
            if e.id != elements.last?.id { Rectangle().fill(Color.filet).frame(height: 1).padding(.leading, 76) }
          }
        }
        .background(Color.surface, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.filet))
      }
      .foregroundStyle(Color.encre)
    }
  }
}

private struct LigneElement: View {
  let atelier: Atelier
  let element: Element
  @State private var deplie = false
  @State private var survole = false
  /// Au-delà, la liste ne se lit plus : le reste est résumé.
  private let montres = 40

  var body: some View {
    let occupante = atelier.occupante(element)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: Pas.m) {
        Coche(etat: atelier.etat(element.choix), libelle: element.titre, active: occupante == nil) { atelier.basculer(element.choix) }
        HStack(spacing: Pas.m) {
          Image(systemName: element.genre.symbole).font(.system(size: 14)).foregroundStyle(Color.encre2).frame(width: 20)
          VStack(alignment: .leading, spacing: 2) {
            Text(element.titre).font(.ligne)
            Text(detail(occupante)).font(.petit).foregroundStyle(occupante == nil ? Color.encre2 : .attention).lineLimit(2)
          }
        }
        .allowsHitTesting(false)
        Spacer(minLength: Pas.l)
        if let occupante, atelier.peutFermer(occupante) {
          Button("Fermer \(occupante.nom)") { atelier.fermer(occupante) }.buttonStyle(BoutonDiscret())
        }
        HStack(spacing: Pas.s) {
          Text(element.octets.enOctets).font(.chiffres).foregroundStyle(occupante == nil ? Color.encre : .encre2).frame(minWidth: 60, alignment: .trailing)
          Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.encre2)
            .rotationEffect(.degrees(deplie ? 90 : 0)).frame(width: 24)
        }
        .allowsHitTesting(false)
      }
      .padding(.leading, Pas.m)
      .padding(.trailing, Pas.s)
      .padding(.vertical, 10)
      // Toute la ligne se presse, sauf la case et le bouton posés dessus.
      .background {
        Button { deplie.toggle() } label: { Color.clear.contentShape(.rect) }.buttonStyle(.plain)
          .accessibilityLabel(deplie ? "Replier \(element.titre)" : "Détail de \(element.titre)")
      }
      if deplie { morceaux(active: occupante == nil) }
    }
    .background(survole ? Color.survol.opacity(0.6) : .clear)
    .onHover { survole = $0 }
  }

  private func detail(_ occupante: Appli?) -> String {
    if let occupante { return "\(occupante.nom) est ouvert\u{A0}: ferme-le pour pouvoir y toucher." }
    guard element.laisses > 0, let par = element.laissesPar else { return element.effet }
    return element.effet + (element.laisses == 1 ? " Un élément reste\u{A0}: \(par) s’en sert." : " \(element.laisses.enFrancais) éléments restent\u{A0}: \(par) s’en sert.")
  }

  private func morceaux(active: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(element.morceaux.prefix(montres)) { m in
        HStack(spacing: Pas.m) {
          Coche(etat: atelier.etat([m.id]), libelle: m.nom, active: active) { atelier.basculer([m.id]) }
          Text(m.nom).font(.corps).lineLimit(1).truncationMode(.middle).help(m.chemins.map(abrege).prefix(5).joined(separator: "\n"))
          Spacer(minLength: Pas.l)
          if let d = m.date { Text(d.ilYA).font(.petit).foregroundStyle(Color.encre2) }
          Text(m.octets.enOctets).font(.chiffres).frame(minWidth: 64, alignment: .trailing)
          Button("Montrer dans le Finder", systemImage: "magnifyingglass") { montrerDansLeFinder(m.chemins[0]) }
            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Color.encre2).frame(width: 24, height: 24).contentShape(.rect)
            .help("Montrer dans le Finder")
        }
        .frame(minHeight: 28)
      }
      let reste = element.morceaux.dropFirst(montres)
      if !reste.isEmpty {
        Text("et \(reste.count.fois("autre")), \((atelier.resultat?.octets(Set(reste.map(\.id))) ?? 0).enOctets)")
          .font(.petit).foregroundStyle(Color.encre2).padding(.leading, 36).frame(minHeight: 28)
      }
    }
    .padding(.leading, 68)
    .padding(.trailing, Pas.s)
    .padding(.bottom, Pas.s)
  }
}

/// La dernière question avant d'effacer : elle nomme ce qui part, et ce qui ne revient pas.
struct Confirmation: View {
  let panier: [(element: Element, morceaux: [Morceau])]
  let gain: Int64
  let nettoyer: () -> Void
  let annuler: () -> Void

  var body: some View {
    let aVerifier = panier.filter { !$0.element.sansRisque }
    let surs = panier.filter { $0.element.sansRisque }
    let jete = panier.contains { $0.element.sort == .corbeille }
    VStack(alignment: .leading, spacing: Pas.l) {
      Text("Supprimer \(gain.enOctets)\u{A0}?").font(.titre)
      if !aVerifier.isEmpty {
        VStack(alignment: .leading, spacing: Pas.s) {
          Text("Tu as coché toi-même\u{A0}:").font(.corps).foregroundStyle(Color.encre2)
          ForEach(aVerifier, id: \.element.id) { e, m in
            HStack(alignment: .firstTextBaseline, spacing: Pas.s) {
              Image(systemName: "eye.circle.fill").foregroundStyle(Color.attention).font(.corps)
              VStack(alignment: .leading, spacing: 2) {
                Text(e.titre).font(.ligne)
                Text(m.prefix(3).map(\.nom).joined(separator: ", ") + (m.count > 3 ? " et \((m.count - 3).fois("autre"))" : "")).font(.petit)
                  .foregroundStyle(Color.encre2).lineLimit(1).truncationMode(.tail)
              }
              Spacer()
              Text(m.reduce(Int64(0)) { $0 + $1.octets }.enOctets).font(.chiffres)
            }
          }
        }
        .padding(Pas.m)
        .background(Color.surface, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.filet))
      }
      if !surs.isEmpty {
        Text(surs.count == 1 ? "« \(surs[0].element.titre) » se refait tout seul." : "\(aVerifier.isEmpty ? "Ces" : "Les") \(surs.count) éléments sans risque se refont tout seuls.")
          .font(.corps)
      }
      Text(jete ? "Les installateurs, les archives et Docker vont à la corbeille. Le reste est effacé pour de bon." : "C’est effacé pour de bon, sans passer par la corbeille.")
        .font(.corps).foregroundStyle(Color.encre2)
      HStack {
        Spacer()
        Button("Annuler", action: annuler).buttonStyle(BoutonDiscret()).keyboardShortcut(.cancelAction)
        Button("Supprimer \(gain.enOctets)", action: nettoyer).buttonStyle(BoutonPrincipal(danger: !aVerifier.isEmpty))
          .keyboardShortcut(aVerifier.isEmpty ? .defaultAction : nil)
      }
    }
    .foregroundStyle(Color.encre)
    .padding(Pas.xl)
    .frame(width: 460)
    .background(Color.fond)
  }
}

private struct Bilan: View {
  let atelier: Atelier
  @State private var tousLesEchecs = false

  var body: some View {
    ScrollView {
      if let p = atelier.dernier {
        VStack(alignment: .leading, spacing: Pas.l) {
          VStack(alignment: .leading, spacing: Pas.xs) {
            Text(p.efface > 0 ? "\(p.rendu.enOctets) rendus" : p.jete > 0 ? "\(p.jete.enOctets) à la corbeille" : "Rien n’a été supprimé").font(.cadran)
              .foregroundStyle(p.lignes.isEmpty ? Color.encre : .libre)
            // Si le compte n'y est pas, on le dit plutôt que de laisser croire.
            if p.efface > 0, p.rendu < p.efface * 8 / 10 {
              Text("\(p.efface.enOctets) étaient attendus\u{A0}: macOS peut mettre quelques minutes à rendre le reste.").font(.corps).foregroundStyle(Color.encre2)
            }
            if p.jete > 0, p.efface > 0 { Text("\(p.jete.enOctets) de plus à la corbeille.").font(.corps).foregroundStyle(Color.encre2) }
          }
          VStack(spacing: 0) {
            ForEach(p.lignes, id: \.self) { l in
              HStack(spacing: Pas.m) {
                Image(systemName: l.sort == .corbeille ? "trash" : "checkmark").foregroundStyle(Color.libre).frame(width: 20)
                Text(l.titre).font(.corps)
                Spacer()
                Text(l.octets.enOctets).font(.chiffres)
              }
              .padding(.horizontal, Pas.m)
              .frame(minHeight: 32)
            }
          }
          .background(Color.surface, in: .rect(cornerRadius: 12))
          .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.filet))
          if !p.echecs.isEmpty { echecs(p.echecs) }
        }
        .foregroundStyle(Color.encre)
        .padding(Pas.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private func echecs(_ e: [Echec]) -> some View {
    VStack(alignment: .leading, spacing: Pas.s) {
      Label(e.count == 1 ? "Un élément est resté" : "\(e.count.enFrancais) éléments sont restés", systemImage: "exclamationmark.triangle.fill")
        .font(.ligne).foregroundStyle(Color.attention)
      ForEach(e.prefix(tousLesEchecs ? 200 : 5), id: \.self) { x in
        VStack(alignment: .leading, spacing: 0) {
          Text(abrege(x.chemin)).font(.petit).lineLimit(1).truncationMode(.middle)
          Text(x.raison).font(.petit).foregroundStyle(Color.encre2)
        }
      }
      if e.count > 5, !tousLesEchecs { Button("Tout voir") { tousLesEchecs = true }.buttonStyle(BoutonDiscret()) }
    }
  }
}

/// Un écran qui ne peut rien faire sans l'accès complet.
struct DemandeDAcces: View {
  let raison: String

  var body: some View {
    Message(
      symbole: "lock", titre: "Il manque l’accès complet au disque",
      texte: raison + " Active NettoyerMonOrdinateur dans Réglages, sous « Accès complet au disque »\u{A0}; macOS proposera ensuite de la rouvrir."
    ) { Button("Ouvrir les réglages") { Acces.ouvrirLesReglages() }.buttonStyle(BoutonPrincipal()) }
  }
}

/// Ce qu'on perd sans l'accès complet, et comment le donner.
struct BandeauAcces: View {
  var body: some View {
    HStack(alignment: .center, spacing: Pas.m) {
      Image(systemName: "lock.fill").foregroundStyle(Color.attention).frame(width: 20)
      VStack(alignment: .leading, spacing: 2) {
        Text("Une partie du disque est cachée").font(.ligne)
        Text("La corbeille, les téléchargements, Docker et Unity n’ont pas été regardés. Active NettoyerMonOrdinateur dans Réglages, sous « Accès complet au disque ».")
          .font(.petit).foregroundStyle(Color.encre2)
      }
      Spacer(minLength: Pas.l)
      Button("Ouvrir les réglages") { Acces.ouvrirLesReglages() }.buttonStyle(BoutonDiscret())
    }
    .foregroundStyle(Color.encre)
    .padding(Pas.m)
    .background(Color.surface, in: .rect(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.attention.opacity(0.5)))
  }
}

/// Une attente dont on voit l'avancée.
struct Avancement: View {
  let part: Double?
  let texte: String

  var body: some View {
    VStack(spacing: Pas.m) {
      ProgressView(value: part).progressViewStyle(.linear).tint(Color.libre).frame(width: 320)
      Text(texte).font(.corps).foregroundStyle(Color.encre2)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// Un écran vide, qui dit quoi faire.
struct Message<Action: View>: View {
  let symbole: String
  let titre: String
  let texte: String
  @ViewBuilder var action: Action

  init(symbole: String, titre: String, texte: String, @ViewBuilder action: () -> Action = { EmptyView() }) {
    self.symbole = symbole
    self.titre = titre
    self.texte = texte
    self.action = action()
  }

  var body: some View {
    VStack(spacing: Pas.m) {
      Image(systemName: symbole).font(.system(size: 28)).foregroundStyle(Color.encre2)
      Text(titre).font(.titre).foregroundStyle(Color.encre)
      Text(texte).font(.corps).foregroundStyle(Color.encre2).multilineTextAlignment(.center).frame(maxWidth: 380)
      action.padding(.top, Pas.xs)
    }
    .padding(Pas.xl)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
