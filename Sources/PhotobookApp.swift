import SwiftUI

@main
struct PhotobookApp: App {
    @StateObject private var Store: BookStore
    @StateObject private var Sync: CloudSync
    @Environment(\.scenePhase) private var Phase

    init() {
        let Library = BookStore()
        _Store = StateObject(wrappedValue: Library)
        _Sync = StateObject(wrappedValue: CloudSync(Library))
    }

    var body: some Scene {
        WindowGroup {
            BookListView()
                .environmentObject(Store)
                .environmentObject(Sync)
        }
        .onChange(of: Phase) {
            if Phase == .active { Sync.Schedule() }
            if Phase == .background { Sync.RunBeforeSuspension() }
        }
    }
}

enum AppInfo {
    static var Version: String {
        let Short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let Build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(Short) (\(Build))"
    }
}
