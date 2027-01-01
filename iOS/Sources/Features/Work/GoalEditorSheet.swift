// Rune Weaver iOS — Create/Edit Goal sheet with native Duo rail close button.

import SwiftUI

struct GoalEditorSheet: View {
    @Bindable var store: AppStore
    let existing: GoalDTO?
    let onSaved: (GoalDetailDTO) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var statement = ""
    @State private var intervalMinutes = 60
    @State private var spaceID: UUID?

    private let cadenceChoices: [(String, Int)] = [
        ("Every 30m", 30),
        ("Hourly", 60),
        ("Every 4h", 240),
        ("Daily", 1440),
        ("Weekly", 10080)
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Goal") {
                    TextField("Short title", text: $title)
                    TextEditor(text: $statement)
                        .frame(minHeight: 110)
                }
                .listRowBackground(RWColors.bgCard)

                Section("Cadence & Space") {
                    Picker("Check-in cadence", selection: $intervalMinutes) {
                        ForEach(cadenceChoices, id: \.1) { label, mins in
                            Text(label).tag(mins)
                        }
                    }
                    Picker("Space", selection: $spaceID) {
                        Text("No Space").tag(UUID?.none)
                        ForEach(store.spaces) { space in
                            Text(space.name).tag(UUID?.some(space.id))
                        }
                    }
                }
                .listRowBackground(RWColors.bgCard)

                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            Spacer()
                            Text(store.workStore.isSaving ? "Saving…" : (existing == nil ? "Create Goal" : "Save Goal"))
                                .font(.system(size: 14, weight: .semibold))
                            Spacer()
                        }
                    }
                    .disabled(
                        store.workStore.isSaving
                            || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || statement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    .listRowBackground(RWColors.accentViolet)
                    .foregroundStyle(.white)
                }
            }
            .scrollContentBackground(.hidden)
            .background(RWColors.bgMain)
            .navigationTitle(existing == nil ? "New Goal" : "Edit Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
                .axisBehavior(.verticalPreferred)
            }
            .onAppear {
                guard let existing else { return }
                title = existing.title
                statement = existing.statement
                intervalMinutes = existing.stepIntervalMinutes
                spaceID = existing.spaceId
            }
        }
        .preferredColorScheme(.dark)
    }

    private func save() async {
        if let existing {
            let patch = GoalPatchRequestDTO(
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                statement: statement.trimmingCharacters(in: .whitespacesAndNewlines),
                stepIntervalMinutes: intervalMinutes,
                spaceId: spaceID,
                clearSpace: spaceID == nil && existing.spaceId != nil
            )
            if let updated = await store.workStore.patchGoal(id: existing.id, patch) {
                onSaved(updated)
                dismiss()
            }
        } else if let created = await store.workStore.createGoal(
            title: title,
            statement: statement,
            stepIntervalMinutes: intervalMinutes,
            spaceId: spaceID
        ) {
            onSaved(created)
            dismiss()
        }
    }
}
