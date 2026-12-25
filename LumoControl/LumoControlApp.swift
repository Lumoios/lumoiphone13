import SwiftUI

@main
struct LumoControlApp: App {
    @StateObject private var model = ControlModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(model.darkMode ? .dark : nil)
        }
    }
}
