// Rune Weaver iOS — Create Space sheet with native Duo rail close button.

import SwiftUI

struct SpaceEditorSheet: View {
    @Bindable var store: AppStore
    let onCreated: (SpaceDetailDTO) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var summary = ""
    @State private var brief = ""
    @State private var colorToken = "purple"

    private let colorChoices = ["purple", "teal", "sky", "amber", "green"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Details") {
                    TextField("Space name", text: $name)
                    TextField("One-line overview", text: $summary)
                }
                .listRowBackground(RWColors.bgCard)

                Section("Context Brief") {
                    TextEditor(text: $brief)
                        .frame(minHeight: 110)
                }
                .listRowBackground(RWColors.bgCard)

                Section("Color") {
                    HStack(spacing: 14) {
                        ForEach(colorChoices, id: \.self) { token in
                            Button { colorToken = token } label: {
                                Circle()
                                    .fill(RWSpaceColors.color(for: token))
                                    .frame(width: 26, height: 26)
                                    .overlay(Circle().stroke(.white, lineWidth: colorToken == token ? 2.5 : 0))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(RWColors.bgCard)

                Section {
                    Button {
                        Task {
                            if let created = await store.workStore.createSpace(
                                name: name,
                                summary: summary,
                                brief: brief,
                                colorToken: colorToken
                            ) {
                                await store.refreshAll()
                                onCreated(created)
                                dismiss()
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text(store.workStore.isSaving ? "Creating…" : "Create Space")
                                .font(.system(size: 14, weight: .semibold))
                            Spacer()
                        }
                    }
                    .disabled(store.workStore.isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .listRowBackground(RWColors.accentViolet)
                    .foregroundStyle(.white)
                }
            }
            .scrollContentBackground(.hidden)
            .background(RWColors.bgMain)
            .navigationTitle("New Space")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
                .axisBehavior(.verticalPreferred)
            }
        }
        .preferredColorScheme(.dark)
    }
}
