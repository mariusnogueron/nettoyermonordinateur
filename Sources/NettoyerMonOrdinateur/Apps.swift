/// Les apps installées, avec ce qu'elles pèsent vraiment : elles, et ce qu'elles ont laissé dans la Bibliothèque.
import Moteur
import SwiftUI

struct Apps: View {
  @Bindable var atelier: Atelier
  @State private var choisie: String?
  @State private var gardes: Set<String> = []
  @State private var tri = [KeyPathComparator(\AppMesuree.total, order: .reverse)]
  @State private var recherche = ""

  private var montrees: [AppMesuree] {
    (atelier.apps ?? []).filter { recherche.isEmpty || $0.app.titre.localizedCaseInsensitiveContains(recherche) }.sorted(using: tri)
  }
  private var app: AppMesuree? { atelier.apps?.first { $0.id == choisie } }

  var body: some View {
    VStack(spacing: 0) {
      EnTete(disque: atelier.disque, vise: app.map(gain) ?? 0, texte: texte) { action }
      if !atelier.acces {
        DemandeDAcces(raison: "Pour mesurer ce que chaque app a gardé, et la retirer entièrement.")
      } else if atelier.apps == nil {
        Avancement(part: nil, texte: "Mesure des apps\u{A0}: \(atelier.appsLues.enFrancais) fichiers lus…").onAppear { atelier.inventorier() }
      } else {
        HStack(spacing: 0) {
          VStack(spacing: 0) {
            HStack {
              TextField("Chercher une app", text: $recherche).textFieldStyle(.roundedBorder).frame(maxWidth: 280)
              Spacer()
            }
            .padding(.horizontal, Pas.xl)
            .padding(.vertical, Pas.m)
            liste
          }
          if let app {
            Rectangle().fill(Color.filet).frame(width: 1)
            Fiche(app: app, ouverte: atelier.ouvertes.contains(app.app.chemin), gardes: $gardes).frame(width: 300)
          }
        }
      }
    }
    .background(Color.fond)
    .onChange(of: choisie) { gardes = [] }
  }

  private func gain(_ a: AppMesuree) -> Int64 { a.octets + a.restes.filter { !gardes.contains($0.id) }.reduce(0) { $0 + $1.octets } }

  @ViewBuilder private var action: some View {
    if let d = app?.app.desinstalleur {
      Button("Ouvrir le désinstalleur") { NSWorkspace.shared.open(URL(fileURLWithPath: d)) }.buttonStyle(BoutonPrincipal())
    } else if atelier.apps != nil {
      Button("Désinstaller") { app.map(desinstaller) }.buttonStyle(BoutonPrincipal()).disabled(app.map { atelier.ouvertes.contains($0.app.chemin) } ?? true)
    }
  }

  private func desinstaller(_ a: AppMesuree) {
    let restes = a.restes.filter { !gardes.contains($0.id) }.map(\.chemin), octets = gain(a)
    Task { await atelier.jeter(a.app.titre, [a.app.racine] + restes, octets: octets, solidaire: true) }
  }

  private var texte: String {
    guard let apps = atelier.apps else { return "Rien ne se supprime sans toi." }
    if let app { return "\(app.app.titre)\u{A0}: \(gain(app).enOctets)" + (gain(app) > app.octets ? " avec ses données" : "") }
    return "\(apps.count.fois("app")), \(apps.reduce(Int64(0)) { $0 + $1.total }.enOctets) avec leurs données"
  }

  private var liste: some View {
    Table(montrees, selection: $choisie, sortOrder: $tri) {
      TableColumn("App", value: \.app.titre) { a in
        HStack(spacing: Pas.s) {
          Image(nsImage: NSWorkspace.shared.icon(forFile: a.app.chemin)).resizable().frame(width: 20, height: 20)
          Text(a.app.titre).lineLimit(1).truncationMode(.middle)
          if atelier.ouvertes.contains(a.app.chemin) { Text("ouverte").font(.petit).foregroundStyle(Color.encre2) }
        }
      }
      .width(min: 180, ideal: 280)
      TableColumn("Version", value: \.app.version) { Text($0.app.version).foregroundStyle(Color.encre2).lineLimit(1) }.width(min: 60, ideal: 90)
      TableColumn("Dernière ouverture", value: \.triDate) { Text($0.ouverte?.ilYA ?? "inconnue").foregroundStyle(Color.encre2) }.width(min: 90, ideal: 120)
      TableColumn("Taille", value: \.total) { Text($0.total.enOctets).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }.width(min: 70, ideal: 80)
    }
    .scrollContentBackground(.hidden)
  }
}

extension AppMesuree {
  var triDate: Date { ouverte ?? .distantPast }
}

private struct Fiche: View {
  let app: AppMesuree
  let ouverte: Bool
  @Binding var gardes: Set<String>

  var body: some View {
    VStack(alignment: .leading, spacing: Pas.l) {
      HStack(spacing: Pas.m) {
        Image(nsImage: NSWorkspace.shared.icon(forFile: app.app.chemin)).resizable().frame(width: 48, height: 48)
        VStack(alignment: .leading, spacing: 2) {
          Text(app.app.titre).font(.section).lineLimit(2)
          Text(app.octets.enOctets + (app.app.version.isEmpty ? "" : ", version \(app.app.version)")).font(.petit).foregroundStyle(Color.encre2)
        }
        Spacer(minLength: 0)
        Button("Montrer dans le Finder", systemImage: "magnifyingglass") { montrerDansLeFinder(app.app.chemin) }
          .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Color.encre2).frame(width: 24, height: 24).contentShape(.rect)
          .help("Montrer dans le Finder")
      }
      if app.app.desinstalleur != nil {
        note("Elle a son propre désinstalleur\u{A0}: c’est lui qui la retire proprement.", "info.circle")
      } else if ouverte {
        note("Elle est ouverte\u{A0}: ferme-la d’abord.", "exclamationmark.triangle.fill", .attention)
      } else if app.app.protegee {
        note("Elle a été installée par un administrateur\u{A0}: macOS te demandera ton mot de passe.", "lock")
      }
      if app.restes.isEmpty {
        Text("Aucune donnée à part dans la Bibliothèque, ou une autre version de cette app s’en sert encore.").font(.petit).foregroundStyle(Color.encre2)
      } else if app.app.desinstalleur == nil {
        VStack(alignment: .leading, spacing: Pas.s) {
          Text("Ses données partent avec elle").font(.ligne)
          ScrollView {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(app.restes) { r in
                HStack(spacing: Pas.s) {
                  Coche(etat: gardes.contains(r.id) ? .rien : .tout, libelle: abrege(r.chemin)) { gardes.formSymmetricDifference([r.id]) }
                  Text(abrege(r.chemin).replacingOccurrences(of: "~/Library/", with: "")).font(.petit).lineLimit(1).truncationMode(.middle).help(abrege(r.chemin))
                  Spacer(minLength: Pas.s)
                  Text(r.octets.enOctets).font(.petitsChiffres).foregroundStyle(Color.encre2)
                }
                .frame(minHeight: 26)
              }
            }
          }
        }
      }
    }
    .foregroundStyle(Color.encre)
    .padding(Pas.l)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color.surface)
  }

  private func note(_ texte: String, _ symbole: String, _ couleur: Color = .encre2) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: Pas.s) {
      Image(systemName: symbole)
      Text(texte)
    }
    .font(.petit).foregroundStyle(couleur)
  }
}
