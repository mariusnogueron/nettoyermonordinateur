/// Les valeurs de l'interface, décidées une fois. Le vert ne sert qu'à une chose : la place libre, ou ce qui va le devenir.
import AppKit
import SwiftUI

extension Color {
  /// Une couleur pour le mode clair, une pour le mode sombre.
  init(_ clair: UInt32, _ sombre: UInt32) {
    func couleur(_ v: UInt32) -> NSColor {
      NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? couleur(sombre) : couleur(clair) })
  }

  static let fond = Color(0xF5F7F5, 0x141715)
  static let surface = Color(0xFFFFFF, 0x1C201E)
  static let survol = Color(0xECF0ED, 0x252A27)
  static let filet = Color(0xDDE3DF, 0x2E3431)
  static let encre = Color(0x16201B, 0xE8EDEA)
  static let encre2 = Color(0x55615B, 0xA3AEA8)
  /// Le disque occupé.
  static let plein = Color(0x33403A, 0xB9C3BD)
  static let libre = Color(0x0B7A4B, 0x45C98A)
  static let surLibre = Color(0xFFFFFF, 0x08170F)
  static let libreLeger = Color(0xDDF0E5, 0x1B3528)
  static let attention = Color(0x8A5200, 0xE5AC4B)
  static let alerte = Color(0xB3261E, 0xFF8A80)
}

extension Font {
  /// Le chiffre qu'on lit en premier. La largeur étendue de San Francisco donne aux nombres l'allure d'un cadran.
  static let cadran = Font.system(size: 34, weight: .semibold).width(.expanded)
  static let titre = Font.system(size: 20, weight: .semibold)
  static let section = Font.system(size: 15, weight: .semibold)
  static let corps = Font.system(size: 13)
  static let ligne = Font.system(size: 13, weight: .medium)
  static let chiffres = Font.system(size: 13, weight: .medium).monospacedDigit()
  static let petit = Font.system(size: 11)
  static let petitsChiffres = Font.system(size: 11).monospacedDigit()
}

/// Les espacements : 4, 8, 12, 16, 24, 32.
enum Pas {
  static let xs: CGFloat = 4
  static let s: CGFloat = 8
  static let m: CGFloat = 12
  static let l: CGFloat = 16
  static let xl: CGFloat = 24
  static let xxl: CGFloat = 32
}

/// Le bouton de l'action principale : un seul par écran.
struct BoutonPrincipal: ButtonStyle {
  var danger = false
  @Environment(\.isEnabled) private var actif

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 13, weight: .semibold).monospacedDigit())
      .padding(.horizontal, Pas.l)
      .frame(minHeight: 32)
      .foregroundStyle(actif ? (danger ? Color(0xFFFFFF, 0x2A0A07) : .surLibre) : .encre2)
      .background(actif ? (danger ? Color.alerte : .libre) : .survol, in: .rect(cornerRadius: 8))
      .opacity(configuration.isPressed ? 0.8 : 1)
      .contentShape(.rect)
  }
}

struct BoutonDiscret: ButtonStyle {
  @State private var survole = false
  @Environment(\.isEnabled) private var actif
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.ligne)
      .padding(.horizontal, Pas.m)
      .frame(minHeight: 28)
      .foregroundStyle(Color.encre)
      .background(survole && actif ? Color.survol : .surface, in: .rect(cornerRadius: 8))
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.filet))
      .opacity(!actif ? 0.4 : configuration.isPressed ? 0.7 : 1)
      .contentShape(.rect)
      .onHover { survole = $0 }
  }
}

/// Une case à trois états : tout, une partie, rien. Celle de macOS suivrait la couleur des réglages, pas le vert de l'app.
struct Coche: View {
  enum Etat { case tout, partie, rien }
  let etat: Etat
  let libelle: String
  var active = true
  let basculer: () -> Void

  var body: some View {
    Button(action: basculer) {
      ZStack {
        RoundedRectangle(cornerRadius: 4).fill(etat == .rien ? Color.surface : active ? .libre : .encre2.opacity(0.5))
        if etat == .rien {
          RoundedRectangle(cornerRadius: 4).strokeBorder(Color.encre2.opacity(active ? 0.7 : 0.3))
        } else {
          Image(systemName: etat == .tout ? "checkmark" : "minus").font(.system(size: 9, weight: .heavy)).foregroundStyle(Color.surLibre)
        }
      }
      .frame(width: 16, height: 16)
      .frame(width: 24, height: 24)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .disabled(!active)
    .accessibilityLabel(libelle)
    .accessibilityValue(etat == .tout ? "coché" : etat == .partie ? "coché en partie" : "décoché")
    .accessibilityAddTraits(.isToggle)
  }
}

extension Date {
  /// « aujourd’hui », « il y a 3 jours », « en mars 2025 ».
  var ilYA: String {
    let jours = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: self), to: Calendar.current.startOfDay(for: .now)).day ?? 0
    switch jours {
    case ...0: return "aujourd’hui"
    case 1: return "hier"
    case ..<45: return "il y a \(jours) jours"
    default: return "en " + formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "fr_FR")))
    }
  }
}

func montrerDansLeFinder(_ chemin: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: chemin)]) }

/// « ~/Library/Caches » plutôt que « /Users/…/Library/Caches ».
func abrege(_ chemin: String) -> String {
  let maison = NSHomeDirectory()
  return chemin == maison ? "~" : chemin.hasPrefix(maison + "/") ? "~" + chemin.dropFirst(maison.count) : chemin
}

func existe(_ chemin: String) -> Bool { access(chemin, F_OK) == 0 }
