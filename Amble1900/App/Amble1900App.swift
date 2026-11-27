import SwiftUI
import UIKit

/// 只有播放页可以横过来（对应鸿蒙版播放页的 AUTO_ROTATION_RESTRICTED），其他页面固定竖屏
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientations: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppDelegate.orientations
    }

    /// 打开 / 关闭播放页时调用
    static func allowLandscape(_ on: Bool) {
        orientations = on ? .allButUpsideDown : .portrait
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for s in scenes {
            for w in s.windows {
                var vc = w.rootViewController
                while let v = vc {
                    v.setNeedsUpdateOfSupportedInterfaceOrientations()
                    vc = v.presentedViewController
                }
            }
            if !on {
                s.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
            }
        }
    }
}

@main
struct Amble1900App: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var player = PlayerService()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(player)
                .tint(Theme.accent)
                .preferredColorScheme(Skin.scheme(player.library.skinMode))
        }
    }
}
