// Rune Weaver iOS — @main SwiftUI + SwiftData app entry point.

import SwiftData
import SwiftUI

@main
struct RuneWeaveriOSApp: App {
    @UIApplicationDelegateAdaptor(RuneWeaverAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    private let container: ModelContainer?
    @State private var store: AppStore

    init() {
        let modelContainer = try? RWModelContainer.make(inMemory: false)
        self.container = modelContainer
        let appStore = AppStore(modelContext: modelContainer?.mainContext)
        self._store = State(initialValue: appStore)
        PushNotificationManager.shared.appStore = appStore
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .task {
                    await store.start()
                }
                .onOpenURL { url in
                    Task {
                        await store.handleDeepLink(url)
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        Task { await store.refreshIfStale() }
                    }
                }
        }
    }

    @ViewBuilder
    private var rootView: some View {
        if let container {
            AdaptiveRootView(store: store)
                .modelContainer(container)
        } else {
            AdaptiveRootView(store: store)
        }
    }
}
