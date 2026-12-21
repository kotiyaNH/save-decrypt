import SwiftUI
import UIKit

extension Color {
    /// 深浅跟随系统的语义色：深色保持原纯黑/亮祖母绿，浅色用系统底+深祖母绿保对比
    static let sdBackground = Color(uiColor: .systemBackground)
    static let sdEmerald = Color(uiColor: UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0.16, green: 0.95, blue: 0.62, alpha: 1)
            : UIColor(red: 0.02, green: 0.52, blue: 0.34, alpha: 1)
    })
    static let sdAmber = Color(uiColor: UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.72, blue: 0.25, alpha: 1)
            : UIColor(red: 0.72, green: 0.42, blue: 0.0, alpha: 1)
    })
}


@main
struct SaveDecryptApp: App {
    @StateObject private var store = RecordStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .tint(Color.sdEmerald)
        }
    }
}
