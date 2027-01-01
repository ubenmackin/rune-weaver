// Rune Weaver iOS — Saved SKILL.md playbooks list section.

import SwiftUI

struct PlaybooksListSection: View {
    @Bindable var store: AppStore
    let onSelect: (WorkDetailSelection) -> Void

    private var work: WorkStore { store.workStore }

    var body: some View {
        if work.skills.isEmpty {
            Section {
                Text("No saved playbooks yet. Tap + to create a reusable SKILL.md playbook.")
                    .font(.system(size: 13))
                    .foregroundStyle(RWColors.textSecondary)
                    .listRowBackground(RWColors.bgCard)
            }
        } else {
            Section {
                ForEach(work.skills) { skill in
                    skillRow(skill)
                }
            } header: {
                RWSectionLabel(text: "Playbooks (\(work.skills.count))")
            }
        }
    }

    private func skillRow(_ skill: SkillSummaryDTO) -> some View {
        HStack(spacing: 8) {
            Button {
                onSelect(.playbook(skill.slug))
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        RWStatusDot(color: skill.enabled ? RWColors.accentViolet : RWColors.textTertiary)
                        Text(skill.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(skill.enabled ? RWColors.textPrimary : RWColors.textSecondary)
                            .lineLimit(1)
                        Text(skill.source.capitalized)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(RWColors.textTertiary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(RWColors.bgSurface, in: Capsule())
                    }
                    if !skill.description.isEmpty {
                        Text(skill.description)
                            .font(.system(size: 12))
                            .foregroundStyle(RWColors.textSecondary)
                            .lineLimit(2)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Toggle("", isOn: Binding(
                get: { skill.enabled },
                set: { _ in
                    Task { await work.toggleSkillEnabled(slug: skill.slug) }
                }
            ))
            .labelsHidden()
            .tint(RWColors.accentViolet)
        }
        .padding(.vertical, 2)
        .listRowBackground(RWColors.bgCard)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                Task { _ = await work.deleteSkill(slug: skill.slug) }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}
