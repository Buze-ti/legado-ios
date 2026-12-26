import SwiftUI

@main
struct LegadoApp: App {
    @StateObject private var sourceStore = SourceStore()
    @StateObject private var libraryStore = LibraryStore()
    @StateObject private var statsStore = StatsStore()

    @AppStorage("themeColorName") private var themeColorName = MD3ThemeColor.teal.rawValue
    @AppStorage("appearanceMode") private var appearanceMode = MD3Appearance.system.rawValue

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(sourceStore)
                .environmentObject(libraryStore)
                .environmentObject(statsStore)
                .tint(MD3ThemeColor(rawValue: themeColorName)?.color ?? MD3ThemeColor.teal.color)
                .preferredColorScheme(MD3Appearance(rawValue: appearanceMode)?.colorScheme)
        }
    }
}
