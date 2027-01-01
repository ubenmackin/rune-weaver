// Rune Weaver iOS — Persisted Work Hub segment and disclosure preferences.

import Foundation
import Observation
import SwiftUI

enum WorkHubSegment: String, CaseIterable, Identifiable, Sendable {
    case spaces
    case goals
    case schedules
    case playbooks

    var id: String { rawValue }

    var label: String {
        switch self {
        case .spaces: "Spaces"
        case .goals: "Goals"
        case .schedules: "Schedules"
        case .playbooks: "Playbooks"
        }
    }

    var systemImage: String {
        switch self {
        case .spaces: "folder"
        case .goals: "target"
        case .schedules: "calendar.badge.clock"
        case .playbooks: "book.pages"
        }
    }
}

/// Persists the active Work Hub segment and collapsible section states in `UserDefaults`.
@Observable
@MainActor
final class WorkHubPreferencesStore {
    private static let segmentKey = "rw.work.segment"
    private static let disclosuresKey = "rw.work.disclosures"

    private let defaults: UserDefaults

    var selectedSegment: WorkHubSegment {
        didSet { defaults.set(selectedSegment.rawValue, forKey: Self.segmentKey) }
    }

    private var disclosures: [String: Bool] {
        didSet { defaults.set(disclosures, forKey: Self.disclosuresKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.segmentKey),
           let parsed = WorkHubSegment(rawValue: raw)
        {
            self.selectedSegment = parsed
        } else {
            self.selectedSegment = .spaces
        }
        self.disclosures = defaults.dictionary(forKey: Self.disclosuresKey) as? [String: Bool] ?? [:]
    }

    func isExpanded(_ key: String, defaultOpen: Bool = true) -> Bool {
        disclosures[key] ?? defaultOpen
    }

    func setExpanded(_ key: String, _ expanded: Bool) {
        disclosures[key] = expanded
    }

    func toggle(_ key: String, defaultOpen: Bool = true) {
        setExpanded(key, !isExpanded(key, defaultOpen: defaultOpen))
    }

    func binding(for key: String, defaultOpen: Bool = true) -> Binding<Bool> {
        Binding(
            get: { self.isExpanded(key, defaultOpen: defaultOpen) },
            set: { self.setExpanded(key, $0) }
        )
    }
}
