/// La fenêtre et ses menus.
import AppKit
import SwiftUI

struct NettoyerMonOrdinateur: App {
  @NSApplicationDelegateAdaptor(Delegue.self) private var delegue
  @State private var atelier = Atelier()

  var body: some Scene {
    Window("NettoyerMonOrdinateur", id: "principale") {
      Contenu(atelier: atelier)
        .frame(minWidth: 900, minHeight: 560)
    }
    .defaultSize(width: 1120, height: 760)
    .windowStyle(.hiddenTitleBar)
    .commands {
      CommandGroup(replacing: .newItem) {}
      CommandMenu("Aller") {
        ForEach(Array(Ecran.allCases.enumerated()), id: \.element) { i, e in
          Button(e.rawValue) { atelier.ecran = e }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
        }
      }
    }
  }
}

final class Delegue: NSObject, NSApplicationDelegate {
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct Contenu: View {
  @Bindable var atelier: Atelier

  var body: some View {
    NavigationSplitView {
      List(Ecran.allCases, selection: Binding { atelier.ecran } set: { if let e = $0 { atelier.ecran = e } }) { e in
        Label(e.rawValue, systemImage: e.symbole).tag(e)
      }
      .navigationSplitViewColumnWidth(200)
      .toolbar(removing: .sidebarToggle)
    } detail: {
      Group {
        switch atelier.ecran {
        case .nettoyage: Nettoyage(atelier: atelier)
        case .fichiers: Fichiers(atelier: atelier)
        case .applications: Apps(atelier: atelier)
        case .carte: Carte(atelier: atelier)
        case .historique: Passages(atelier: atelier)
        }
      }
      .background(Color.fond.ignoresSafeArea())
      .overlay(alignment: .bottom) { if let a = atelier.annonce { Bulle(atelier: atelier, annonce: a) } }
    }
    .tint(.libre)
    .task { await atelier.suivreLesApps() }
  }
}

/// Ce qui vient de se passer, avec de quoi l'annuler. Reste dix secondes.
private struct Bulle: View {
  let atelier: Atelier
  let annonce: Atelier.Annonce

  var body: some View {
    HStack(spacing: Pas.m) {
      Text(annonce.texte).font(.corps)
      if let l = annonce.ligne { Button("Annuler") { atelier.remettre(l) }.buttonStyle(BoutonDiscret()) }
      Button("Fermer", systemImage: "xmark") { atelier.annonce = nil }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Color.encre2).frame(width: 24, height: 24)
    }
    .foregroundStyle(Color.encre)
    .padding(.leading, Pas.l)
    .padding([.trailing, .vertical], Pas.s)
    .background(Color.surface, in: .rect(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.filet))
    .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    .padding(Pas.xl)
    .task(id: annonce.id) {
      try? await Task.sleep(for: .seconds(10))
      if !Task.isCancelled, atelier.annonce?.id == annonce.id { atelier.annonce = nil }
    }
  }
}
