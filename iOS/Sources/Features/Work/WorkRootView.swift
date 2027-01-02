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
        .onChange(of: work.preferences.selectedSegment) { _, newSegment in
            if let selected = regularSelection, !selected.matches(newSegment), work.pendingSelection == nil {
                regularSelection = nil
            }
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
            workDetailView(for: selection, showsNavigationTitle: true, onSelect: { next in
                work.preferences.selectedSegment = next.segment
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
            .frame(width: 316)
            .overlay(alignment: .trailing) { RWColors.hairline.frame(width: 1) }

            Group {
                if let selected = regularSelection {
                    workDetailView(for: selected, showsNavigationTitle: false, onSelect: { next in
                        work.preferences.selectedSegment = next.segment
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

    private var segmentBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(WorkHubSegment.allCases) { segment in
                    let isSelected = work.preferences.selectedSegment == segment
                    Button {
                        work.preferences.selectedSegment = segment
                    } label: {
                        Text(segment.label)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isSelected ? RWColors.textPrimary : RWColors.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? RWColors.bgSurfaceHi : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(RWColors.bgCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(RWColors.hairline, lineWidth: 1)
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(RWColors.bgMain)
    }

    private func workList(onSelect: @escaping (WorkDetailSelection) -> Void) -> some View {
        VStack(spacing: 0) {
            segmentBar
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
            .contentMargins(.top, 4, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(RWColors.bgMain)
            .refreshable {
                await store.refreshAll()
                await work.loadWorkLists()
            }
        }
        .background(RWColors.bgMain)
    }

    @ViewBuilder
    private func workDetailView(
        for selection: WorkDetailSelection,
        showsNavigationTitle: Bool,
        onSelect: @escaping (WorkDetailSelection) -> Void,
        onDismiss: @escaping () -> Void
    ) -> some View {
        switch selection {
        case let .space(id):
            SpaceDetailView(
                store: store,
                spaceID: id,
                showsNavigationTitle: showsNavigationTitle,
                onOpenGoal: { onSelect(.goal($0)) },
                onOpenSchedule: { onSelect(.schedule($0)) },
                onDeleted: onDismiss
            )
        case let .goal(id):
            GoalDetailView(store: store, goalID: id, showsNavigationTitle: showsNavigationTitle, onDeleted: onDismiss)
        case let .schedule(id):
            ScheduleDetailView(store: store, jobID: id, showsNavigationTitle: showsNavigationTitle, onDeleted: onDismiss)
        case let .playbook(slug):
            PlaybookDetailView(store: store, slug: slug, showsNavigationTitle: showsNavigationTitle, onDeleted: onDismiss)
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

extension View {
    @ViewBuilder
    func rwDetailNavigationTitle(_ title: String, enabled: Bool) -> some View {
        if enabled {
            self
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
        } else {
            self
        }
    }
}
