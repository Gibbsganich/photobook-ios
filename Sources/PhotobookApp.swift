import SwiftUI

@main
struct PhotobookApp: App {
    @StateObject private var Store = BookStore()

    var body: some Scene {
        WindowGroup {
            BookListView()
                .environmentObject(Store)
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
