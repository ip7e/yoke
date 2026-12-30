import SwiftUI

// MARK: - Border configuration

struct BorderConfig {
    var color: CGColor
    var glowColor: CGColor
    var glowRadius: CGFloat
    var strokeWidth: CGFloat
    var cornerRadius: CGFloat
}

// MARK: - Skin protocol

@MainActor
protocol YokeSkin {
    var borderConfig: BorderConfig { get }
    func makeView(keys: KeyState) -> AnyView
}
