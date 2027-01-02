// Rune Weaver iOS — Adaptive flat Work Hub container (Spaces | Goals | Schedules | Playbooks).

import SwiftUI

struct WorkRootView: View {
    @Bindable var store: AppStore
    let layout: DeviceLayoutClass
    @State private var compactSelection: WorkDetailSelection?
    @State private var regularSelection: WorkDetailSelection?

    private var work: WorkStore { store.workStore }

    private var isRegular: Bool {
        layout == .regularPortrait || layout == .regularLandscape
    }

    var body: some View {
        Group {
            if isRegular {
                regularSplit
            } else {
                compactList
            }
        }
        .background(RWColors.bgMain)
        .task {
            if store.isPaired, work.goals.isEmpty, work.skills.isEmpty {
                await work.loadWorkLists()
            }
        }
        .onChange(of: store.isPaired) { _, isPaired in
            if isPaired {
                Task { await work.loadWorkLists(silent: true) }
            }
        }
        .onAppear {
            consumePendingSelection()
        }
        .onChange(of: work.pendingSelection) { _, _ in
            consumePendingSelection()
        }
        .sheet(item: $store.workStore.activeCreateSheet) { kind in
            createSheet(for: kind)
        }
    }

    private var compactList: some View {
        workList { selection in
            compactSelection = selection
        }
        .navigationDestination(item: $compactSelection) { selection in
            workDetailView(for: selection, onSelect: { next in
                compactSelection = next
            }, onDismiss: {
                compactSelection = nil
            })
        }
    }

    private var regularSplit: some View {
        HStack(spacing: 0) {
            workList { selection in
                regularSelection = selection
            }
            .frame(width: 300)
            .overlay(alignment: .trailing) { RWColors.hairline.frame(width: 1) }

            Group {
                if let selected = regularSelection {
                    workDetailView(for: selected, onSelect: { next in
                        regularSelection = next
                    }, onDismiss: {
                        regularSelection = nil
                    })
                } else {
                    emptyDetailCanvas
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func workList(onSelect: @escaping (WorkDetailSelection) -> Void) -> some View {
        List {
            if let error = work.workError {
                Section {
                    HStack(spacing: 8) {
                        RWStatusDot(color: RWColors.dotRed)
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(RWColors.dotRed)
                    }
                    .listRowBackground(RWColors.bgCard)
                }
            }

            Section {
                Picker("Work Section", selection: $store.workStore.preferences.selectedSegment) {
                    ForEach(WorkHubSegment.allCases) { segment in
                        Text(segment.label).tag(segment)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            }

            switch work.preferences.selectedSegment {
            case .spaces:
                SpacesListSection(store: store, onSelect: onSelect)
            case .goals:
                GoalsListSection(store: store, onSelect: onSelect)
            case .schedules:
                SchedulesAndWaitsSection(store: store, onSelect: onSelect)
            case .playbooks:
                PlaybooksListSection(store: store, onSelect: onSelect)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(RWColors.bgMain)
        .refreshable {
            await store.refreshAll()
            await work.loadWorkLists()
        }
    }

    @ViewBuilder
    private func workDetailView(
        for selection: WorkDetailSelection,
        onSelect: @escaping (WorkDetailSelection) -> Void,
        onDismiss: @escaping () -> Void
    ) -> some View {
        switch selection {
        case let .space(id):
            SpaceDetailView(
                store: store,
                spaceID: id,
                onOpenGoal: { onSelect(.goal($0)) },
                onOpenSchedule: { onSelect(.schedule($0)) },
                onDeleted: onDismiss
            )
        case let .goal(id):
            GoalDetailView(store: store, goalID: id, onDeleted: onDismiss)
        case let .schedule(id):
            ScheduleDetailView(store: store, jobID: id, onDeleted: onDismiss)
        case let .playbook(slug):
            PlaybookDetailView(store: store, slug: slug, onDeleted: onDismiss)
        }
    }

    @ViewBuilder
    private func createSheet(for kind: WorkCreateSheetKind) -> some View {
        switch kind {
        case .space:
            SpaceEditorSheet(store: store) { created in
                selectCreated(.space(created.space.id))
            }
        case .goal:
            GoalEditorSheet(store: store, existing: nil) { created in
                selectCreated(.goal(created.goal.id))
            }
        case .schedule:
            ScheduleEditorSheet(store: store, existing: nil) { created in
                selectCreated(.schedule(created.id))
            }
        case .playbook:
            PlaybookEditorSheet(store: store, existing: nil) { created in
                selectCreated(.playbook(created.slug))
            }
        }
    }

    private func selectCreated(_ selection: WorkDetailSelection) {
        if isRegular {
            regularSelection = selection
        } else {
            compactSelection = selection
        }
    }

    private func consumePendingSelection() {
        guard let pending = work.pendingSelection else { return }
        work.pendingSelection = nil
        selectCreated(pending)
    }

    private var emptyDetailCanvas: some View {
        VStack(spacing: 10) {
            Image(systemName: work.preferences.selectedSegment.systemImage)
                .font(.system(size: 28))
                .foregroundStyle(RWColors.accentViolet)
            Text("Select a \(work.preferences.selectedSegment.label.dropLast())")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(RWColors.textPrimary)
            Text("Or tap + to create a new item.")
                .font(.system(size: 12.5))
                .foregroundStyle(RWColors.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RWColors.bgMain)
    }
}
