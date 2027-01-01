import SwiftUI
import UIKit

struct NativeTabContent {
    let id: AppTab
    let title: String
    /// 選んでも形は変えず、色だけを変える（カレンダーと砂時計には、同じ形の塗りつぶしがないため）
    let systemImage: String
    let content: AnyView
}

struct ScheduleReturnContext {
    var renderedRevision = 0
    var revision: () -> Int = { 0 }
    var isSelected: (AppTab) -> Bool = { _ in true }
}

private struct ScheduleReturnContextKey: EnvironmentKey {
    static let defaultValue = ScheduleReturnContext()
}

extension EnvironmentValues {
    var scheduleReturnContext: ScheduleReturnContext {
        get { self[ScheduleReturnContextKey.self] }
        set { self[ScheduleReturnContextKey.self] = newValue }
    }
}

@MainActor
struct NativeTabContainer: UIViewControllerRepresentable {
    @ObservedObject var router: TabRouter
    let tabs: [NativeTabContent]
    let tint: UIColor
    let onUserRetap: (AppTab) -> Void
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UITabBarController {
        let target = UITabBarController()
        target.viewControllers = tabs.map { tab in
            let host = UIHostingController(rootView: root(tab))
            host.tabBarItem = UITabBarItem(title: tab.title, image: UIImage(systemName: tab.systemImage), selectedImage: UIImage(systemName: tab.systemImage))
            return host
        }
        target.customizableViewControllers = nil
        updateUIViewController(target, context: context)
        return target
    }

    func updateUIViewController(_ target: UITabBarController, context: Context) {
        guard let hosts = target.viewControllers, hosts.count == tabs.count else { return }
        for (host, tab) in zip(hosts, tabs) {
            (host as? UIHostingController<AnyView>)?.rootView = root(tab)
        }
        target.tabBar.tintColor = tint
        target.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        context.coordinator.attach(target, tabs: tabs.map(\.id), router: router, onUserRetap: onUserRetap)
        context.coordinator.applySelection(router.selectedTab)
    }

    private func root(_ tab: NativeTabContent) -> AnyView {
        AnyView(tab.content.appTextDefaults().environment(\.locale, locale).environment(\.dynamicTypeSize, dynamicTypeSize)
            // 自分で作った`UIHostingController`の中には、届かないことがある
            .environment(\.scenePhase, scenePhase)
            .environment(\.colorScheme, colorScheme).tint(Color(uiColor: tint))
            .environment(\.scheduleReturnContext, ScheduleReturnContext(
                renderedRevision: router.programmaticSelectionRevision,
                revision: { router.programmaticSelectionRevision }, isSelected: { router.selectedTab == $0 })))
    }

    static func dismantleUIViewController(_ target: UITabBarController, coordinator: Coordinator) { coordinator.detach(from: target) }

    // This is v15's owned-delegate boundary, without fixture counters or interception.
    final class Coordinator: NSObject, UITabBarControllerDelegate {
        private weak var controller: UITabBarController?
        private weak var router: TabRouter?
        private var tabs: [AppTab] = []
        private var returnGate = NativeTabReturnGate()
        private var onUserRetap: ((AppTab) -> Void)?

        func attach(_ target: UITabBarController, tabs: [AppTab], router: TabRouter, onUserRetap: @escaping (AppTab) -> Void) {
            if controller !== target { detach(); controller = target; target.delegate = self }
            self.tabs = tabs
            self.router = router
            self.onUserRetap = onUserRetap
        }

        func applySelection(_ tab: AppTab) {
            guard let target = controller, let index = tabs.firstIndex(of: tab), target.viewControllers?.indices.contains(index) == true else { return }
            if target.selectedIndex != index { target.selectedIndex = index }
        }

        func detach(from target: UITabBarController? = nil) {
            if let target, controller !== target { return }
            returnGate.cancel()
            if controller?.delegate === self { controller?.delegate = nil }
            controller = nil
            router = nil
            onUserRetap = nil
        }

        func tabBarController(_ target: UITabBarController, didSelect viewController: UIViewController) {
            guard target === controller, target.delegate === self,
                  let index = target.viewControllers?.firstIndex(of: viewController), tabs.indices.contains(index), let router else { return }
            let tab = tabs[index]
            let previousTab = router.selectedTab
            let isRetap = previousTab == tab
            router.selectFromNativeUser(tab)
            guard isRetap else { returnGate.cancel(); return }
            let request = returnGate.begin(programRevision: router.programmaticSelectionRevision, index: index)
            DispatchQueue.main.async { [weak self, weak target, weak router] in
                guard let self, let target, let router,
                      self.controller === target, target.delegate === self, router.selectedTab == tab,
                      self.returnGate.consume(request, programRevision: router.programmaticSelectionRevision, selectedIndex: target.selectedIndex) else { return }
                self.onUserRetap?(tab)
            }
        }
    }
}
