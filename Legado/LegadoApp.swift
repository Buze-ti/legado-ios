import SwiftUI

/// 阅读 Legado（iOS 重写版）
/// 界面布局借鉴安卓 Legado（阅读）：底部四 tab 书架 / 发现 / 订阅 / 我的。
/// 书源引擎与阅读器复用自同作者的书阁项目，未复制 Legado 安卓源码。
@main
struct LegadoApp: App {
    @StateObject private var store = LibraryStore()
    @StateObject private var sourceStore = SourceStore()
    @StateObject private var stats = ReadingStatsStore()
    /// 全局外观：system 跟随系统 / light 浅色 / dark 深色（夜间）。
    @AppStorage("appAppearance") private var appAppearance: String = "system"

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(sourceStore)
                .environmentObject(stats)
                .tint(Theme.accent)
                .preferredColorScheme(appAppearance == "dark" ? .dark
                                      : appAppearance == "light" ? .light : nil)
        }
    }
}

enum Theme {
    /// Legado 安卓版默认主题偏蓝灰，这里用深青灰 + 橙色点缀。
    static let accent = Color(red: 0.90, green: 0.35, blue: 0.13)
    static let pageBackground = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1)
            : UIColor(red: 0.98, green: 0.98, blue: 0.97, alpha: 1)
    })
    static let cardBackground = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.13, green: 0.13, blue: 0.15, alpha: 1)
            : UIColor.white
    })
    static let secondaryText = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.62, green: 0.62, blue: 0.66, alpha: 1)
            : UIColor(red: 0.55, green: 0.55, blue: 0.58, alpha: 1)
    })
}
