import SwiftUI

@main
struct KTVPadApp: App {
    @StateObject private var store = QueueStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(LibraryStore.shared)
                .preferredColorScheme(.dark)
        }
    }
}
