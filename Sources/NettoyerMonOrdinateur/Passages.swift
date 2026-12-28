/// Les nettoyages passés : ce qui est parti, quand, et le moyen de reprendre ce qui est encore dans la corbeille.
import Moteur
import SwiftUI

struct Passages: View {
  let atelier: Atelier

  var body: some View {
    VStack(spacing: 0) {
      EnTete(disque: atelier.disque, vise: 0, texte: texte) { EmptyView() }
      if atelier.passages.isEmpty {
        Message(symbole: "clock.arrow.circlepath", titre: "Aucun nettoyage pour l’instant", texte: "Tout ce que tu supprimeras sera noté ici, avec la place rendue.")
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: Pas.xl) { ForEach(atelier.passages) { passage($0) } }.padding(Pas.xl)
        }
      }
    }
    .background(Color.fond)
  }

  private var texte: String {
    let rendu = atelier.passages.reduce(Int64(0)) { $0 + $1.rendu }
    return rendu > 0 ? "\(rendu.enOctets) rendus depuis le début" : "Rien n’a encore été effacé."
  }

  private func passage(_ p: Passage) -> some View {
    VStack(alignment: .leading, spacing: Pas.s) {
      HStack(alignment: .firstTextBaseline) {
        Text(p.date.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "fr_FR")))).font(.section)
        Spacer()
        Text(p.efface > 0 ? "\(p.rendu.enOctets) rendus" : "\(p.jete.enOctets) à la corbeille").font(.chiffres).foregroundStyle(p.efface > 0 ? Color.libre : .encre2)
      }
      VStack(spacing: 0) {
        ForEach(p.lignes, id: \.self) { l in
          HStack(spacing: Pas.m) {
            Image(systemName: l.sort == .corbeille ? "trash" : "checkmark").foregroundStyle(Color.encre2).frame(width: 20)
            VStack(alignment: .leading, spacing: 0) {
              Text(l.titre).font(.corps)
              Text(l.combien == 1 ? abrege(l.chemins[0]) : "\(l.combien.enFrancais) éléments, dont \(abrege(l.chemins[0]))").font(.petit).foregroundStyle(Color.encre2)
                .lineLimit(1).truncationMode(.middle)
            }
            .help(l.chemins.prefix(20).map(abrege).joined(separator: "\n"))
            Spacer()
            if l.corbeille.values.contains(where: existe) { Button("Remettre") { atelier.remettre(l) }.buttonStyle(BoutonDiscret()) }
            Text(l.octets.enOctets).font(.chiffres).frame(minWidth: 64, alignment: .trailing)
          }
          .padding(.horizontal, Pas.m)
          .frame(minHeight: 40)
        }
      }
      .background(Color.surface, in: .rect(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.filet))
    }
    .foregroundStyle(Color.encre)
  }
}
