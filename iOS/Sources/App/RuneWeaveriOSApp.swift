// Rune Weaver iOS — @main SwiftUI + SwiftData app entry point.

import SwiftData
import SwiftUI

@main
struct RuneWeaveriOSApp: App {
    private let container: ModelContainer?
    @State private var store: AppStore

    init() {
        let modelContainer = try? RWModelContainer.make(inMemory: false)
        self.container = modelContainer
        self._store = State(initialValue: AppStore(modelContext: modelContainer?.mainContext))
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
