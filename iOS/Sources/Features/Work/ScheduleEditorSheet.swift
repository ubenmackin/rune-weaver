// Rune Weaver iOS — Create/Edit One-Off Check-in & Recurring Cron/Monitor sheet.

import SwiftUI

struct ScheduleEditorSheet: View {
    @Bindable var store: AppStore
    let existing: SchedulerJobDTO?
    let onSaved: (SchedulerJobDTO) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var mode: String = "oneoff"
    @State private var name = ""
    @State private var prompt = ""
    @State private var runAt = Date().addingTimeInterval(3600)
    @State private var cronPreset = "0 7 * * *"
    @State private var customCron = "0 7 * * *"
    @State private var isMonitor = false
    @State private var spaceID: UUID?

    private let presets: [(String, String)] = [
        ("Daily 7:00 AM", "0 7 * * *"),
        ("Weekdays 9:00 AM", "0 9 * * 1-5"),
        ("Hourly", "0 * * * *"),
        ("Weekly Mon 8 AM", "0 8 * * 1"),
        ("Custom Cron", "custom")
    ]

    private var effectiveSchedule: String {
        if mode == "oneoff" { return "" }
        return cronPreset == "custom" ? customCron.trimmingCharacters(in: .whitespacesAndNewlines) : cronPreset
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Type") {
                    Picker("Schedule Type", selection: $mode) {
                        Text("One-Off Check-in").tag("oneoff")
                        Text("Recurring Cron").tag("cron")
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(RWColors.bgCard)

                Section("Details") {
                    TextField("Job name", text: $name)
                    TextEditor(text: $prompt)
                        .frame(minHeight: 100)
                }
                .listRowBackground(RWColors.bgCard)

                if mode == "oneoff" {
                    Section("When") {
                        DatePicker("Fire at", selection: $runAt, in: Date()...)
                    }
                    .listRowBackground(RWColors.bgCard)
                } else {
                    Section("Cadence") {
                        Picker("Preset", selection: $cronPreset) {
                            ForEach(presets, id: \.1) { label, value in
                                Text(label).tag(value)
                            }
                        }
                        if cronPreset == "custom" {
                            TextField("0 7 * * *", text: $customCron)
                                .font(.system(size: 14, design: .monospaced))
                                .autocapitalization(.none)
                        }
                        Toggle("Stateful Monitor (diff changes)", isOn: $isMonitor)
                            .tint(RWColors.accentViolet)
                    }
                    .listRowBackground(RWColors.bgCard)
                }

                Section("Space") {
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
                            Text(store.workStore.isSaving ? "Saving…" : (existing == nil ? "Create Schedule" : "Save Schedule"))
                                .font(.system(size: 14, weight: .semibold))
                            Spacer()
                        }
                    }
                    .disabled(!canSave)
                    .listRowBackground(RWColors.accentViolet)
                    .foregroundStyle(.white)
                }
            }
            .scrollContentBackground(.hidden)
            .background(RWColors.bgMain)
            .navigationTitle(existing == nil ? "New Schedule" : "Edit Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
                .axisBehavior(.verticalPreferred)
            }
            .onAppear { populateIfEditing() }
        }
        .preferredColorScheme(.dark)
    }

    private var canSave: Bool {
        if store.workStore.isSaving { return false }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if mode == "cron", effectiveSchedule.isEmpty { return false }
        return true
    }

    private func populateIfEditing() {
        guard let existing else { return }
        name = existing.name
        prompt = existing.prompt
        spaceID = existing.spaceID
        isMonitor = existing.isMonitor
        if let existingRunAt = existing.runAt {
            mode = "oneoff"
            runAt = existingRunAt
        } else {
            mode = "cron"
            if presets.contains(where: { $0.1 == existing.schedule }) {
                cronPreset = existing.schedule
            } else {
                cronPreset = "custom"
                customCron = existing.schedule
            }
        }
    }

    private func save() async {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing {
            let patch = UpdateSchedulerJobDTO(
                name: trimmedName,
                schedule: effectiveSchedule,
                prompt: trimmedPrompt,
                enabled: existing.enabled,
                runAt: mode == "oneoff" ? runAt : nil,
                clearRunAt: mode == "cron" && existing.isOneOff ? true : nil,
                spaceID: spaceID,
                isMonitor: mode == "cron" ? isMonitor : false
            )
            if let updated = await store.workStore.updateJob(id: existing.id, patch) {
                await store.refreshAll()
                onSaved(updated)
                dismiss()
            }
        } else {
            let request = NewSchedulerJobDTO(
                name: trimmedName,
                schedule: effectiveSchedule,
                prompt: trimmedPrompt,
                enabled: true,
                runAt: mode == "oneoff" ? runAt : nil,
                spaceID: spaceID,
                isMonitor: mode == "cron" ? isMonitor : false
            )
            if let created = await store.workStore.createJob(request) {
                await store.refreshAll()
                onSaved(created)
                dismiss()
            }
        }
    }
}
