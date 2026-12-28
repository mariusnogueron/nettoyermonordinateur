/// Dessine l'icône : le disque en tuiles, comme sur la carte, et la place libre en vert. `swift mac/icone.swift mac/icone.png`
import AppKit

func couleur(_ v: UInt32) -> NSColor {
  NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
}

let cote = 1024
let image = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: cote, pixelsHigh: cote, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
  bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)

// Le fond va jusqu'aux bords : macOS arrondit lui-même.
NSGradient(starting: couleur(0x26312C), ending: couleur(0x121714))!.draw(in: NSRect(x: 0, y: 0, width: cote, height: cote), angle: -90)

func tuile(_ x: CGFloat, _ y: CGFloat, _ l: CGFloat, _ h: CGFloat, _ haut: UInt32, _ bas: UInt32) {
  // y part du haut, comme on lit l'image.
  let forme = NSBezierPath(roundedRect: NSRect(x: x, y: CGFloat(cote) - y - h, width: l, height: h), xRadius: 40, yRadius: 40)
  NSGradient(starting: couleur(haut), ending: couleur(bas))!.draw(in: forme, angle: -90)
}

let gris: (UInt32, UInt32) = (0xD3DBD6, 0xB4BFB8)
tuile(184, 184, 372, 372, gris.0, gris.1)
tuile(588, 184, 252, 170, gris.0, gris.1)
tuile(588, 386, 252, 170, gris.0, gris.1)
tuile(184, 588, 170, 252, gris.0, gris.1)
tuile(386, 588, 454, 252, 0x5BE0A0, 0x2FB579)

try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
