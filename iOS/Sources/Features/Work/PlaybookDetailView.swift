// Rune Weaver iOS — Playbook (SKILL.md) detail view with rendered GFM Markdown.

import SwiftUI
import Textual

struct PlaybookDetailView: View {
    @Bindable var store: AppStore
    let slug: String
    var showsNavigationTitle: Bool = true
    let onDeleted: () -> Void

    @State private var showEditSheet = false
    @State private var confirmDelete = false

    private var work: WorkStore { store.workStore }
    private var doc: SkillDocumentDTO? {
        work.selectedSkillDocument?.slug == slug ? work.selectedSkillDocument : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !showsNavigationTitle {
                    Text(doc?.name ?? slug)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(RWColors.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let doc {
                    headerCard(doc)
                    bodyCard(doc)
                } else if work.isLoadingDetail {
                    ProgressView().tint(RWColors.accentViolet).frame(maxWidth: .infinity).padding(.top, 40)
                } else {
                    Text("Playbook content unavailable offline.")
                        .font(.system(size: 13))
                        .foregroundStyle(RWColors.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .rwCard()
                }
            }
            .padding(16)
        }
        .background(RWColors.bgMain)
        .rwDetailNavigationTitle(doc?.name ?? slug, enabled: showsNavigationTitle)
        .task(id: slug) {
            await work.loadSkillDocument(slug: slug)
        }
        .sheet(isPresented: $showEditSheet) {
            if let existing = doc {
                PlaybookEditorSheet(store: store, existing: existing) { updated in
                    work.selectedSkillDocument = updated
                }
            }
        }
        .confirmationDialog("Delete Playbook?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Playbook", role: .destructive) {
                Task {
                    if await work.deleteSkill(slug: slug) {
                        store.showToast("Playbook deleted")
                        onDeleted()
                    }
                }
            }
        }
    }

    private func headerCard(_ doc: SkillDocumentDTO) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(doc.slug)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(RWColors.textTertiary)
                Text(doc.source.capitalized)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(RWColors.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RWColors.bgSurface, in: Capsule())
                Spacer()
                Toggle("Enabled", isOn: Binding(
                    get: { doc.enabled },
                    set: { _ in
                        Task { await work.toggleSkillEnabled(slug: doc.slug) }
                    }
                ))
                .labelsHidden()
                .tint(RWColors.accentViolet)
            }
            if !doc.description.isEmpty {
                Text(doc.description)
                    .font(.system(size: 13))
                    .foregroundStyle(RWColors.textSecondary)
            }
            HStack(spacing: 8) {
                Button {
                    showEditSheet = true
                } label: {
                    Label("Edit", systemImage: "pencil")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(RWColors.accentViolet, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)

                Spacer()

                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13))
                        .foregroundStyle(RWColors.dotRed)
                        .padding(8)
                        .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete Playbook")
            }
        }
        .padding(14)
        .rwCard(accentStripe: RWColors.stripeBriefing)
    }

    private func bodyCard(_ doc: SkillDocumentDTO) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RWSectionLabel(text: "Playbook Instructions")
            StructuredText(markdown: MarkdownSanitizer.normalize(doc.body))
                .font(.system(size: 14))
                .foregroundStyle(RWColors.textPrimary)
                .tint(RWColors.accentViolet)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .rwCard()
    }
}
