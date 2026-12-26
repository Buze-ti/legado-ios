import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case shelf
    case explore
    case rss
    case profile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shelf: return "书架"
        case .explore: return "发现"
        case .rss: return "订阅"
        case .profile: return "我的"
        }
    }

    var systemImage: String {
        switch self {
        case .shelf: return "books.vertical"
        case .explore: return "safari"
        case .rss: return "dot.radiowaves.up.forward"
        case .profile: return "person"
        }
    }

    var selectedSystemImage: String {
        switch self {
        case .shelf: return "books.vertical.fill"
        case .explore: return "safari.fill"
        case .rss: return "dot.radiowaves.up.forward"
        case .profile: return "person.fill"
        }
    }
}

/// MD3 风格底部导航：surfaceContainer 底色 + 选中项 primaryContainer 药丸指示器。
/// 四个 tab 的视图常驻层级（只切透明度），各自的 NavigationStack 状态不丢。
struct ContentView: View {
    @State private var selectedTab: AppTab = .shelf

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                BookshelfView(selectedTab: $selectedTab)
                    .opacity(selectedTab == .shelf ? 1 : 0)
                    .allowsHitTesting(selectedTab == .shelf)
                ExploreView(selectedTab: $selectedTab)
                    .opacity(selectedTab == .explore ? 1 : 0)
                    .allowsHitTesting(selectedTab == .explore)
                RssView()
                    .opacity(selectedTab == .rss ? 1 : 0)
                    .allowsHitTesting(selectedTab == .rss)
                ProfileView()
                    .opacity(selectedTab == .profile ? 1 : 0)
                    .allowsHitTesting(selectedTab == .profile)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomBar
        }
        .background(MD3Color.surface)
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 0) {
                ForEach(AppTab.allCases) { tab in
                    tabButton(tab)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
        .background(MD3Color.surfaceContainer.ignoresSafeArea(edges: .bottom))
    }

    private func tabButton(_ tab: AppTab) -> some View {
        let selected = selectedTab == tab
        return Button {
            selectedTab = tab
        } label: {
            VStack(spacing: 3) {
                Image(systemName: selected ? tab.selectedSystemImage : tab.systemImage)
                    .font(.system(size: 20, weight: selected ? .semibold : .regular))
                    .frame(width: 56, height: 30)
                    .background(
                        selected ? MD3Color.primaryContainer : Color.clear,
                        in: Capsule()
                    )
                Text(tab.title)
                    .font(.caption2.weight(selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? MD3Color.primary : MD3Color.onSurfaceVariant)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
