// Rune Weaver iOS — Persisted Chats vs. Automations filter and disclosure states (UserDefaults).

import Foundation
import Observation
import SwiftUI

/// Top-level filter mirroring Web `SidebarTab`.
enum ChatListFilter: String, CaseIterable, Identifiable, Sendable {
    case chats
    case automations

    var id: String { rawValue }

    var label: String {
        switch self {
        case .chats: "Chats"
        case .automations: "Automations"
        }
    }
}

/// Persists the selected chat filter and every collapsible section/Space disclosure across launches.
@Observable
@MainActor
final class ChatSidebarPreferencesStore {
    static let filterKey = "runeweaver.ios.chat.listFilter"
    static let disclosuresKey = "runeweaver.ios.chat.disclosures.v1"

    static let defaultDisclosures: [String: Bool] = [
        "section:spaces": true,
        "section:today": true,
        "section:yesterday": true,
        "section:last_week": true,
        "section:older": true,
        "section:auto_scheduled": true,
        "section:auto_heartbeats": false,
        "section:auto_goals": true,
        "section:auto_webhooks": true
    ]

    private let defaults: UserDefaults

    var selectedFilter: ChatListFilter {
        didSet {
            defaults.set(selectedFilter.rawValue, forKey: Self.filterKey)
        }
    }

    private(set) var disclosures: [String: Bool]

    init(defaults: UserDefaults = UserDefaults(suiteName: KeychainTokenStore.appGroup) ?? .standard) {
        self.defaults = defaults
        let rawFilter = defaults.string(forKey: Self.filterKey) ?? ""
        self.selectedFilter = ChatListFilter(rawValue: rawFilter) ?? .chats
        if let data = defaults.data(forKey: Self.disclosuresKey),
           let decoded = try? JSONDecoder().decode([String: Bool].self, from: data)
        {
            self.disclosures = decoded
        } else {
            self.disclosures = [:]
        }
    }

    func isExpanded(_ key: String, defaultOpen: Bool? = nil) -> Bool {
        if let explicit = disclosures[key] {
            return explicit
        }
        if let fallback = Self.defaultDisclosures[key] {
            return fallback
        }
        return defaultOpen ?? false
    }

    func setExpanded(_ key: String, _ value: Bool) {
        disclosures[key] = value
        if let data = try? JSONEncoder().encode(disclosures) {
            defaults.set(data, forKey: Self.disclosuresKey)
        }
    }

    func toggle(_ key: String, defaultOpen: Bool? = nil) {
        setExpanded(key, !isExpanded(key, defaultOpen: defaultOpen))
    }

    func binding(for key: String, defaultOpen: Bool? = nil) -> Binding<Bool> {
        Binding(
            get: { self.isExpanded(key, defaultOpen: defaultOpen) },
            set: { self.setExpanded(key, $0) }
        )
    }
}
