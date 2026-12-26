import SwiftUI

/// 订阅：安卓 Legado 的 RSS 订阅 tab。第一版先做空状态，
/// RSS 源导入与文章阅读后续版本再加，这里不放假数据。
struct RssView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                EmptyStateView(
                    icon: "dot.radiowaves.up.forward",
                    title: "还没有订阅",
                    message: "RSS 订阅功能还在路上，\n后续版本会支持导入订阅源和阅读文章。"
                )
            }
            .background(Theme.pageBackground)
            .navigationTitle("订阅")
        }
    }
}
