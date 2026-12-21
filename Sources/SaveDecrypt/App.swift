import SwiftUI

@main
struct SaveDecryptApp: App {
    @StateObject private var store = RecordStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .tint(Color(red: 0.16, green: 0.95, blue: 0.62))
                .preferredColorScheme(.dark)
        }
    }
}
