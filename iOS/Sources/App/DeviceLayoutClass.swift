// Rune Weaver iOS — Deterministic 4-form-factor layout classifier.

import CoreGraphics
import Foundation
import SwiftUI

/// The four supported Rune Weaver iOS/iPadOS layouts.
enum DeviceLayoutClass: String, Sendable, CaseIterable, Equatable {
    /// Standard tall phone (iPhone 16/17/18 portrait) — bottom Liquid Glass tab bar.
    case iphonePortrait
    /// iPhone Duo Outer cover display — right-edge floating Liquid Glass Side Rail (no bottom bar).
    case duoOuterPortrait
    /// iPhone Duo Inner Portrait / iPad Portrait — compact left rail + 2-column grid.
    case regularPortrait
    /// iPhone Duo Inner Landscape / iPad Landscape — 3-column NavigationSplitView studio.
    case regularLandscape

    static func resolve(
        size: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass?,
        safeAreaTrailing: CGFloat = 0,
        forceDuoOuter: Bool = false
    ) -> DeviceLayoutClass {
        if forceDuoOuter {
            return .duoOuterPortrait
        }
        let width = max(1, size.width)
        let height = max(1, size.height)
        if horizontalSizeClass == .regular {
            return width > height ? .regularLandscape : .regularPortrait
        }
        if safeAreaTrailing >= 44 {
            return .duoOuterPortrait
        }
        let aspectRatio = height / width
        return aspectRatio <= 1.55 ? .duoOuterPortrait : .iphonePortrait
    }
}

/// Primary flat top-level navigation hubs.
enum AppTab: String, CaseIterable, Identifiable, Sendable {
    case home
    case chat
    case inbox
    case work

    var id: String { rawValue }

    var label: String {
        switch self {
        case .home: "Home"
        case .chat: "Chat"
        case .inbox: "Inbox"
        case .work: "Work"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .chat: "bubble.left"
        case .inbox: "tray"
        case .work: "briefcase"
        }
    }

    var selectedSystemImage: String {
        switch self {
        case .home: "house.fill"
        case .chat: "bubble.left.fill"
        case .inbox: "tray.fill"
        case .work: "briefcase.fill"
        }
    }
}
