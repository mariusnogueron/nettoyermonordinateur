// swift-tools-version: 6.1
import PackageDescription

let package = Package(
  name: "NettoyerMonOrdinateur",
  platforms: [.macOS(.v15)],
  targets: [
    .target(name: "Moteur"),
    .executableTarget(name: "NettoyerMonOrdinateur", dependencies: ["Moteur"]),
    // Sans Xcode, le pont entre Testing et Foundation est livré sans son module : on s'en passe, ici seulement.
    .testTarget(name: "MoteurTests", dependencies: ["Moteur"], swiftSettings: [.unsafeFlags(["-Xfrontend", "-disable-cross-import-overlays"])]),
  ],
  swiftLanguageModes: [.v5]
)
