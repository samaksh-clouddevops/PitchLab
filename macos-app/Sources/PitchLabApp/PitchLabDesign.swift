import SwiftUI
import AppKit

/// Shared semantic values for PitchLab's native macOS interface.
enum PitchLabDesign {
    static let accent = Color(red: 0.22, green: 0.39, blue: 0.88)
    static let secondaryAction = Color(red: 0.12, green: 0.49, blue: 0.48)
    static let successAction = Color(red: 0.17, green: 0.49, blue: 0.35)
    static let warmAction = Color(red: 0.72, green: 0.36, blue: 0.16)
    static let referencePitch = Color(red: 0.57, green: 0.55, blue: 0.91)
    static let accuratePitch = Color(red: 0.32, green: 0.70, blue: 0.53)
    static let pitchWarning = Color(nsColor: .systemOrange)
    static let separator = Color(nsColor: .separatorColor)
    static let canvas = Color(nsColor: .textBackgroundColor)
    static let sidebarWidth: CGFloat = 212

    enum Space {
        static let tight: CGFloat = 4
        static let related: CGFloat = 8
        static let group: CGFloat = 12
        static let standard: CGFloat = 16
        static let section: CGFloat = 24
        static let transition: CGFloat = 32
    }

    enum TypeStyle {
        static let hero = Font.system(size: 29, weight: .semibold, design: .rounded)
        static let page = Font.system(size: 25, weight: .semibold, design: .rounded)
        static let section = Font.system(size: 17, weight: .semibold, design: .rounded)
        static let body = Font.system(size: 14, weight: .regular)
        static let detail = Font.system(size: 13, weight: .regular)
        static let caption = Font.system(size: 11, weight: .medium)
        static let metric = Font.system(size: 21, weight: .semibold, design: .rounded)
        static let technical = Font.system(size: 11, weight: .medium, design: .monospaced)
    }
}
