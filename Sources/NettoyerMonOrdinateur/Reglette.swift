/// Le disque à l'échelle, en haut de chaque écran : ce qui est pris, ce dont on parle (en vert), et ce qui est libre.
import Moteur
import SwiftUI

struct Reglette: View {
  let disque: Disque
  /// Les octets dont l'écran parle.
  let vise: Int64
  /// Vrai s'ils vont revenir : ils sont alors en vert. Sinon la réglette les situe seulement, sur un fond pâli.
  var gain = true
  @Environment(\.accessibilityReduceMotion) private var calme

  private var pris: Int64 { max(0, disque.total - disque.libre) }

  var body: some View {
    VStack(spacing: Pas.xs) {
      GeometryReader { g in
        let large = max(0, g.size.width - 4)
        let part = { (o: Int64) in large * CGFloat(min(1, Double(o) / Double(max(1, disque.total)))) }
        // Trois points au moins : un petit gain se voit quand même.
        let visee = vise > 0 ? max(3, part(min(vise, pris))) : 0
        HStack(spacing: 2) {
          RoundedRectangle(cornerRadius: 4).fill(Color.plein.opacity(visee > 0 && !gain ? 0.3 : 1)).frame(width: max(0, part(pris) - visee))
          if visee > 0 { RoundedRectangle(cornerRadius: min(4, visee / 2)).fill(gain ? Color.libre : .plein).frame(width: visee) }
          RoundedRectangle(cornerRadius: 4).strokeBorder(Color.encre2.opacity(0.45))
        }
        .animation(calme ? nil : .easeInOut(duration: 0.35), value: vise)
        .animation(calme ? nil : .easeInOut(duration: 0.5), value: disque)
      }
      .frame(height: 28)
      graduations
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Disque")
    .accessibilityValue("\(disque.libre.enOctets) libres sur \(disque.total.enOctets)" + (vise > 0 && gain ? ", \(vise.enOctets) choisis" : ""))
  }

  private var graduations: some View {
    GeometryReader { g in
      let pas = Int64(200_000_000_000)
      ForEach(Array(stride(from: Int64(0), to: max(1, disque.total - pas / 2), by: Int64.Stride(pas))), id: \.self) { o in
        Text(o == 0 ? "0" : "\(o / 1_000_000_000)")
          .position(x: max(4, g.size.width * CGFloat(Double(o) / Double(max(1, disque.total)))), y: 7)
      }
      Text(disque.total.enOctets).frame(maxWidth: .infinity, alignment: .trailing)
    }
    .font(.petitsChiffres)
    .foregroundStyle(Color.encre2)
    .frame(height: 14)
  }
}

/// L'en-tête commun : le grand chiffre, la réglette, et l'action de l'écran à droite.
struct EnTete<Action: View>: View {
  let disque: Disque
  let vise: Int64
  var gain = true
  let texte: String
  @ViewBuilder let action: Action

  var body: some View {
    VStack(alignment: .leading, spacing: Pas.m) {
      HStack(alignment: .center, spacing: Pas.l) {
        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: Pas.s) {
            Text(disque.libre.enOctets).font(.cadran).foregroundStyle(Color.encre).contentTransition(.numericText())
            Text("libres").font(.section).foregroundStyle(Color.encre2)
          }
          .help(aide)
          Text(texte).font(.corps.monospacedDigit()).foregroundStyle(Color.encre2)
        }
        Spacer(minLength: Pas.l)
        action
      }
      Reglette(disque: disque, vise: vise, gain: gain)
    }
    .padding(.horizontal, Pas.xl)
    .padding(.top, Pas.xs)
    .padding(.bottom, Pas.m)
    .background(Color.fond)
    .overlay(alignment: .bottom) { Rectangle().fill(Color.filet).frame(height: 1) }
  }

  private var aide: String {
    let plus = disque.annonce - disque.libre
    guard plus > 1_000_000_000 else { return "Place libre sur le disque" }
    return "Le Finder annonce \(disque.annonce.enOctets)\u{A0}: il compte aussi \(plus.enOctets) que macOS peut libérer seul."
  }
}
