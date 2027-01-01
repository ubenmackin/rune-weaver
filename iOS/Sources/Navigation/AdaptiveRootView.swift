// Rune Weaver iOS — Native SwiftUI TabView + NavigationStack adaptive root shell.

import SwiftUI

private struct ViewportMetrics: Equatable, Sendable {
    let size: CGSize
    let safeAreaTrailing: CGFloat
}

struct AdaptiveRootView: View {
    @Bindable var store: AppStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var viewport = ViewportMetrics(size: CGSize(width: 402, height: 874), safeAreaTrailing: 0)

    private var forceDuoOuter: Bool {
        ProcessInfo.processInfo.arguments.contains("-RuneWeaverDuoOuter")
    }

    private var layout: DeviceLayoutClass {
        DeviceLayoutClass.resolve(
            size: viewport.size,
            horizontalSizeClass: horizontalSizeClass,
            safeAreaTrailing: viewport.safeAreaTrailing,
            forceDuoOuter: forceDuoOuter
        )
    }

    var body: some View {
        TabView(selection: $store.selectedTab) {
            Tab(AppTab.home.label, systemImage: AppTab.home.systemImage, value: AppTab.home) {
                NavigationStack {
                    homeDestination
                        .navigationTitle("Weaver")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbarBackgroundVisibility(.automatic, for: .navigationBar)
                        .toolbar {
                            sharedToolbar
                        }
                }
            }

            Tab(AppTab.chat.label, systemImage: AppTab.chat.systemImage, value: AppTab.chat) {
                NavigationStack {
                    ChatRootView(store: store, layout: layout)
                        .navigationTitle("Chat")
                        .toolbarBackgroundVisibility(.automatic, for: .navigationBar)
                        .toolbar {
                            chatToolbar
                        }
                }
            }

            Tab(AppTab.inbox.label, systemImage: AppTab.inbox.systemImage, value: AppTab.inbox) {
                NavigationStack {
                    InboxView(store: store)
                        .navigationTitle("Inbox")
                        .toolbarBackgroundVisibility(.automatic, for: .navigationBar)
                        .toolbar {
                            sharedToolbar
                        }
                }
            }
            .badge(store.approvals.count)

            Tab(AppTab.work.label, systemImage: AppTab.work.systemImage, value: AppTab.work) {
                NavigationStack {
                    WorkRootView(store: store, layout: layout)
                        .navigationTitle("Work")
                        .toolbarBackgroundVisibility(.automatic, for: .navigationBar)
                        .toolbar {
                            workToolbar
                        }
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
        .toolbarVerticalBehavior(.automatic)
        .toolbarVerticalCompressionBehavior(.prefersTabBar)
        .tabViewSidebarHeader {
            sidebarHeader
        }
        .tabViewSidebarBottomBar {
            sidebarBottomBar
        }
        .tint(RWColors.accentViolet)
        .onGeometryChange(for: ViewportMetrics.self) { proxy in
            ViewportMetrics(
                size: proxy.size,
                safeAreaTrailing: proxy.safeAreaInsets.trailing
            )
        } action: { newValue in
            viewport = newValue
        }
        .overlay(alignment: .top) {
            if let toast = store.toastMessage {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(RWColors.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .rwLiquidGlass(cornerRadius: 99)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: store.toastMessage)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $store.showSystemSheet) {
            PairingView(store: store)
        }
        .sheet(isPresented: $store.showVoicePlaceholder) {
            VoiceModeSheet(store: store)
        }
    }

    @ViewBuilder
    private var homeDestination: some View {
        if layout == .regularLandscape {
            HStack(spacing: 0) {
                HomeView(store: store, layout: layout)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                InspectorColumnView(store: store)
                    .frame(width: 268)
                    .background(RWColors.bgMain)
                    .overlay(alignment: .leading) { RWColors.hairline.frame(width: 1) }
            }
            .background(RWColors.bgMain)
        } else {
            HomeView(store: store, layout: layout)
        }
    }

    @ToolbarContentBuilder
    private var sharedToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                store.showVoicePlaceholder = true
            } label: {
                Image(systemName: "mic.fill")
            }
            .accessibilityLabel("Voice Mode")
        }
        .axisBehavior(.verticalPreferred)

        ToolbarItem(placement: .topBarTrailing) {
            Button {
                store.showSystemSheet = true
            } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("System and Pairing")
        }
    }

    @ToolbarContentBuilder
    private var chatToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                store.openNewChat()
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .accessibilityLabel("New Chat")
        }
        .axisBehavior(.verticalPreferred)

        sharedToolbar
    }

    @ToolbarContentBuilder
    private var workToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                store.workStore.presentCreateSheetForActiveSegment()
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Create \(store.workStore.preferences.selectedSegment.label)")
        }
        .axisBehavior(.verticalPreferred)

        sharedToolbar
    }

    private var sidebarHeader: some View {
        Button {
            store.showSystemSheet = true
        } label: {
            HStack(spacing: 10) {
                WispAvatarView(color: store.personaColor, mood: store.wispMood, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Rune Weaver")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(RWColors.textPrimary)
                    HStack(spacing: 5) {
                        RWStatusDot(color: store.isReachable ? RWColors.dotGreen : RWColors.dotAmber)
                        Text(store.isReachable ? "Operational" : "Offline")
                            .font(.system(size: 11))
                            .foregroundStyle(RWColors.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private var sidebarBottomBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !store.spaces.isEmpty {
                HStack(spacing: 6) {
                    RWStatusDot(color: RWColors.accentViolet)
                    Text("\(store.spaces.count) synced \(store.spaces.count == 1 ? "Space" : "Spaces")")
                        .font(.system(size: 11.5))
                        .foregroundStyle(RWColors.textSecondary)
                }
                .padding(.horizontal, 4)
            }

            Button {
                store.showVoicePlaceholder = true
            } label: {
                Label("Voice Mode", systemImage: "mic.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RWColors.accentViolet, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
    }
}

private struct InspectorColumnView: View {
    @Bindable var store: AppStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                RWSectionLabel(text: "Inspector")

                VStack(alignment: .leading, spacing: 6) {
                    Text("Always-On")
                        .font(.system(size: 11))
                        .foregroundStyle(RWColors.textTertiary)
                    HStack(spacing: 6) {
                        RWStatusDot(color: store.isReachable ? RWColors.dotGreen : RWColors.dotAmber)
                        Text(store.health?.resilience?.mode == "crash_guarded" ? "Crash-Guarded" : "Connected")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(RWColors.textPrimary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .rwCard()

                if let top = store.approvals.first {
                    RWSectionLabel(text: "Top Pending")
                    ApprovalCardView(
                        approval: top,
                        compact: true,
                        onApproveOnce: {
                            Task {
                                await store.decideApproval(
                                    id: top.id,
                                    approved: true,
                                    duration: "thisTime",
                                    surface: "dashboard"
                                )
                            }
                        },
                        onApproveAlways: {
                            Task {
                                await store.decideApproval(
                                    id: top.id,
                                    approved: true,
                                    duration: "forever",
                                    surface: "dashboard"
                                )
                            }
                        },
                        onDeny: {
                            Task {
                                await store.decideApproval(
                                    id: top.id,
                                    approved: false,
                                    duration: "thisTime",
                                    surface: "dashboard"
                                )
                            }
                        },
                        onAnswer: { ans in
                            Task { await store.respondToQuestion(id: top.id, answer: ans) }
                        }
                    )
                }

                if let active = store.activeRuns.first {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            RWStatusDot(color: RWColors.accentViolet)
                            Text("Active Task")
                                .font(.system(size: 11))
                                .foregroundStyle(RWColors.textTertiary)
                        }
                        Text(active.message)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(RWColors.textPrimary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .rwCard(accentStripe: RWColors.stripeActivity)
                }
            }
            .padding(14)
        }
    }
}
