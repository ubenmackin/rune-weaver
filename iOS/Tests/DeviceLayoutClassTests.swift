// Rune Weaver iOS — Tests for deterministic 4-form-factor layout classification.

import CoreGraphics
@testable import RuneWeaveriOS
import SwiftUI
import Testing

struct DeviceLayoutClassTests {
    @Test
    func `Standard tall iPhone resolves to iphonePortrait`() {
        let layout = DeviceLayoutClass.resolve(
            size: CGSize(width: 402, height: 874),
            horizontalSizeClass: .compact
        )
        #expect(layout == .iphonePortrait)
    }

    @Test
    func `Short wide iPhone Duo outer display resolves to duoOuterPortrait`() {
        let layout = DeviceLayoutClass.resolve(
            size: CGSize(width: 440, height: 620),
            horizontalSizeClass: .compact
        )
        #expect(layout == .duoOuterPortrait)
    }

    @Test
    func `Compact display with trailing rail safe area resolves to duoOuterPortrait`() {
        let layout = DeviceLayoutClass.resolve(
            size: CGSize(width: 402, height: 874),
            horizontalSizeClass: .compact,
            safeAreaTrailing: 56
        )
        #expect(layout == .duoOuterPortrait)
    }

    @Test
    func `Launch flag forces duoOuterPortrait even on tall phone`() {
        let layout = DeviceLayoutClass.resolve(
            size: CGSize(width: 402, height: 874),
            horizontalSizeClass: .compact,
            forceDuoOuter: true
        )
        #expect(layout == .duoOuterPortrait)
    }

    @Test
    func `iPad / Duo inner portrait resolves to regularPortrait`() {
        let layout = DeviceLayoutClass.resolve(
            size: CGSize(width: 820, height: 1180),
            horizontalSizeClass: .regular
        )
        #expect(layout == .regularPortrait)
    }

    @Test
    func `iPad / Duo inner landscape resolves to regularLandscape`() {
        let layout = DeviceLayoutClass.resolve(
            size: CGSize(width: 1180, height: 820),
            horizontalSizeClass: .regular
        )
        #expect(layout == .regularLandscape)
    }
}
