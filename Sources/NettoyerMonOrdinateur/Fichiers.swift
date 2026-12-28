/// Les gros fichiers de ton dossier personnel, du plus lourd au plus léger. Ils vont à la corbeille, jamais effacés d'un coup.
import Moteur
import QuickLook
import SwiftUI

struct Fichiers: View {
  @Bindable var atelier: Atelier
  @State private var choix: Set<String> = []
  @State private var tri = [KeyPathComparator(\GrosFichier.octets, order: .reverse)]
  @State private var famille: GrosFichier.Famille?
  @State private var recherche = ""
  @State private var apercu: URL?

  private var montres: [GrosFichier] {
    atelier.gros.filter { (famille == nil || $0.famille == famille) && (recherche.isEmpty || $0.chemin.localizedCaseInsensitiveContains(recherche)) }.sorted(using: tri)
  }
  private var choisis: [GrosFichier] { atelier.gros.filter { choix.contains($0.id) && $0.refus == nil } }

  var body: some View {
    let gain = choisis.reduce(Int64(0)) { $0 + $1.octets }
    VStack(spacing: 0) {
      EnTete(disque: atelier.disque, vise: gain, texte: texte(gain)) { action(gain) }
      switch atelier.fouille {
      case .repos where !atelier.acces: DemandeDAcces(raison: "Pour lire le disque entier\u{A0}: tes documents, tes téléchargements, tes vidéos.")
      case .repos: invitation
      case .encours(let vus, let sur): Avancement(part: sur > 0 ? min(0.99, Double(vus) / Double(sur)) : nil, texte: "Lecture du disque entier…")
      case .faite: atelier.gros.isEmpty ? AnyView(Message(symbole: "doc", titre: "Aucun gros fichier", texte: "Rien ne dépasse 100\u{A0}Mo dans ton dossier personnel.")) : AnyView(liste)
      }
    }
    .background(Color.fond)
  }

  private var invitation: some View {
    Message(
      symbole: "doc", titre: "Tes plus gros fichiers",
      texte: "Vidéos, archives, projets, machines virtuelles\u{A0}: tout ce qui dépasse 100\u{A0}Mo. La lecture du disque entier prend une à deux minutes, et sert aussi à la carte."
    ) { Button("Lire le disque") { atelier.fouiller() }.buttonStyle(BoutonPrincipal()).keyboardShortcut(.defaultAction) }
  }

  private func texte(_ gain: Int64) -> String {
    switch atelier.fouille {
    case .repos: return "Rien ne se supprime sans toi."
    case .encours(let vus, let sur): return "\(vus.enFrancais) éléments lus sur \(max(vus, sur).enFrancais)"
    case .faite:
      if choisis.isEmpty, let refus = atelier.gros.first(where: { choix.contains($0.id) })?.refus { return refus }
      if atelier.gros.isEmpty { return "Disque lu en entier" }
      return choisis.isEmpty
        ? "\(atelier.gros.count.fois("fichier")) de plus de 100\u{A0}Mo, \(atelier.gros.reduce(Int64(0)) { $0 + $1.octets }.enOctets) en tout"
        : "\(choisis.count) choisi\(choisis.count > 1 ? "s" : ""), \(gain.enOctets)" + (choisis.contains(where: \.synchronise) ? ". Attention, une partie est synchronisée avec tes autres appareils." : "")
    }
  }

  @ViewBuilder private func action(_ gain: Int64) -> some View {
    switch atelier.fouille {
    case .repos: EmptyView()
    case .encours: Button("Arrêter") { atelier.arreterLaFouille() }.buttonStyle(BoutonDiscret()).keyboardShortcut(.cancelAction)
    case .faite:
      HStack(spacing: Pas.s) {
        Button("Relire le disque", systemImage: "arrow.clockwise") { atelier.fouiller() }.labelStyle(.iconOnly).buttonStyle(BoutonDiscret()).keyboardShortcut("r")
          .help("Relire le disque")
        Button("Mettre à la corbeille") { jeter() }.buttonStyle(BoutonPrincipal()).disabled(choisis.isEmpty)
      }
    }
  }

  private func jeter() {
    let f = choisis
    let titre = f.count == 1 ? f[0].nom : "\(f.count) fichiers"
    choix = []
    Task { await atelier.jeter(titre, f.map(\.chemin), octets: f.reduce(0) { $0 + $1.octets }) }
  }

  private var liste: some View {
    VStack(spacing: 0) {
      HStack(spacing: Pas.m) {
        Menu {
          Picker("Type", selection: $famille) {
            Text("Tous les types").tag(GrosFichier.Famille?.none)
            Divider()
            ForEach(GrosFichier.Famille.allCases.filter { f in atelier.gros.contains { $0.famille == f } }, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
          }
          .pickerStyle(.inline).labelsHidden()
        } label: {
          HStack(spacing: Pas.s) {
            Text(famille?.rawValue ?? "Tous les types")
            Image(systemName: "chevron.up.chevron.down").font(.petit).foregroundStyle(Color.encre2)
          }
        }
        .menuStyle(.button).buttonStyle(BoutonDiscret()).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Type\u{A0}: \(famille?.rawValue ?? "tous")")
        TextField("Chercher un nom ou un dossier", text: $recherche).textFieldStyle(.roundedBorder).frame(maxWidth: 280)
        Spacer()
      }
      .padding(.horizontal, Pas.xl)
      .padding(.vertical, Pas.m)
      Table(montres, selection: $choix, sortOrder: $tri) {
        TableColumn("Nom", value: \.nom) { f in
          HStack(spacing: Pas.s) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: f.chemin)).resizable().frame(width: 16, height: 16)
            Text(f.nom).lineLimit(1).truncationMode(.middle).foregroundStyle(f.refus == nil ? Color.encre : .encre2)
            if f.synchronise {
              Image(systemName: "arrow.triangle.2.circlepath").font(.petit).foregroundStyle(Color.attention)
                .help("Synchronisé par Syncthing\u{A0}: supprimé ici, il partira aussi de tes autres appareils.").accessibilityLabel("Synchronisé avec tes autres appareils")
            }
          }
          .help(f.refus ?? abrege(f.chemin))
        }
        .width(min: 180, ideal: 300)
        TableColumn("Dossier", value: \.dossier) { f in Text(abrege(f.dossier)).lineLimit(1).truncationMode(.head).foregroundStyle(Color.encre2).help(abrege(f.dossier)) }
          .width(min: 120, ideal: 240)
        TableColumn("Type", value: \.famille.rawValue) { Text($0.famille.rawValue).foregroundStyle(Color.encre2) }.width(min: 70, ideal: 100)
        TableColumn("Utilisé", value: \.triDate) { Text($0.date?.ilYA ?? "inconnu").foregroundStyle(Color.encre2) }.width(min: 90, ideal: 120)
        TableColumn("Taille", value: \.octets) { Text($0.octets.enOctets).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }.width(min: 70, ideal: 80)
      }
      .contextMenu(forSelectionType: String.self) { ids in
        Button("Montrer dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting(ids.map { URL(fileURLWithPath: $0) }) }
        if ids.count == 1, let un = ids.first { Button("Coup d’œil (espace)") { apercu = URL(fileURLWithPath: un) } }
      } primaryAction: { ids in ids.first.map(montrerDansLeFinder) }
      .onKeyPress(.space) {
        guard let un = montres.first(where: { choix.contains($0.id) }) else { return .ignored }
        apercu = URL(fileURLWithPath: un.chemin)
        return .handled
      }
      .quickLookPreview($apercu)
      .scrollContentBackground(.hidden)
    }
  }
}

extension GrosFichier {
  var triDate: Date { date ?? .distantPast }
}
