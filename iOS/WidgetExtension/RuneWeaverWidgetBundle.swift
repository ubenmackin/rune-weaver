// Rune Weaver Widget Extension — Bundle entrypoint.

import SwiftUI
import WidgetKit

@main
struct RuneWeaverWidgetBundle: WidgetBundle {
    var body: some Widget {
        WeaverStatusWidget()
        WeaverNextUpWidget()
        WeaverRunLiveActivity()
    }
}
