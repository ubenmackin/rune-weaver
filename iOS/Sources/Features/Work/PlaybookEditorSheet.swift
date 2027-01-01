// Rune Weaver iOS — Create/Edit Playbook (SKILL.md) sheet with native Duo rail close button.

import SwiftUI

struct PlaybookEditorSheet: View {
    @Bindable var store: AppStore
    let existing: SkillDocumentDTO?
    let onSaved: (SkillDocumentDTO) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var description = ""
    @State private var bodyText = ""
    @State private var enabled = true

    var body: some View {
        NavigationStack {
            Form {
                Section("Playbook") {
                    TextField("Name", text: $name)
                    TextField("Short description", text: $description)
                    Toggle("Enabled", isOn: $enabled)
                        .tint(RWColors.accentViolet)
                }
                .listRowBackground(RWColors.bgCard)

                Section("Markdown Instructions") {
                    TextEditor(text: $bodyText)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(minHeight: 220)
                }
                .listRowBackground(RWColors.bgCard)

                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            Spacer()
                            Text(store.workStore.isSaving ? "Saving…" : (existing == nil ? "Create Playbook" : "Save Playbook"))
                                .font(.system(size: 14, weight: .semibold))
                            Spacer()
                        }
                    }
                    .disabled(
                        store.workStore.isSaving
                            || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    .listRowBackground(RWColors.accentViolet)
                    .foregroundStyle(.white)
                }
            }
            .scrollContentBackground(.hidden)
            .background(RWColors.bgMain)
            .navigationTitle(existing == nil ? "New Playbook" : "Edit Playbook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
                .axisBehavior(.verticalPreferred)
            }
            .onAppear {
                guard let existing else { return }
                name = existing.name
                description = existing.description
                bodyText = existing.body
                enabled = existing.enabled
            }
        }
        .preferredColorScheme(.dark)
    }

    private func save() async {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDesc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing {
            let patch = UpdateSkillRequestDTO(
                name: trimmedName,
                description: trimmedDesc,
                body: bodyText,
                enabled: enabled
            )
            if let updated = await store.workStore.updateSkill(slug: existing.slug, patch) {
                onSaved(updated)
                dismiss()
            }
        } else if let created = await store.workStore.createSkill(
            name: trimmedName,
            description: trimmedDesc,
            body: bodyText,
            enabled: enabled
        ) {
            onSaved(created)
            dismiss()
        }
    }
}
