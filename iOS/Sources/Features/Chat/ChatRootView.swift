// Rune Weaver iOS — Adaptive Chat container (compact stack push vs. regular 2-column split).

import SwiftUI

struct ChatRootView: View {
    @Bindable var store: AppStore
    let layout: DeviceLayoutClass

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
            if store.chatStore.sessions.isEmpty, store.isPaired {
                await store.chatStore.loadSessions()
            }
        }
        .onChange(of: store.isPaired) { _, isPaired in
            if isPaired {
                Task { await store.chatStore.loadSessions() }
            }
        }
    }

    private var compactList: some View {
        SessionListView(
            store: store,
            onSelectSession: { id in
                Task { await store.chatStore.openSession(id: id) }
            },
            onNewChat: { spaceID in
                store.chatStore.startNewDraft(spaceID: spaceID)
            }
        )
        .navigationDestination(isPresented: $store.chatStore.isCompactThreadPresented) {
            ChatThreadView(store: store)
        }
    }

    private var regularSplit: some View {
        HStack(spacing: 0) {
            SessionListView(
                store: store,
                onSelectSession: { id in
                    Task { await store.chatStore.openSession(id: id) }
                },
                onNewChat: { spaceID in
                    store.chatStore.startNewDraft(spaceID: spaceID)
                }
            )
            .frame(width: 280)
            .overlay(alignment: .trailing) { RWColors.hairline.frame(width: 1) }

            ChatThreadView(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
