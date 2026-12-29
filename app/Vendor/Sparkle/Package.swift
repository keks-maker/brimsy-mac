// swift-tools-version: 5.9
// Sparkle als geprüftes Binärpaket: Version und Prüfsumme stehen hier, SwiftPM
// lehnt jede abweichende Datei ab.
import PackageDescription

let package = Package(
    name: "Sparkle",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "Sparkle", targets: ["Sparkle"])],
    targets: [
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"
        )
    ]
)
