import UIKit

/// Which way up the app may be. Players turn it sideways.
@MainActor
enum Orientation {
    static var allowed: UIInterfaceOrientationMask = .allButUpsideDown
    private(set) static var sideways = false

    static func turn(sideways wanted: Bool) {
        sideways = wanted
        allowed = wanted ? .landscape : .allButUpsideDown
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            // The player is shown over the root, so every layer has to ask again.
            var controller = scene.windows.first { $0.isKeyWindow }?.rootViewController
            while let current = controller {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = current.presentedViewController
            }
            // Going back, the phone's own position decides, starting upright.
            scene.requestGeometryUpdate(
                .iOS(interfaceOrientations: wanted ? .landscape : .portrait)
            ) { _ in }
        }
        // Afterwards turning the phone works as usual again.
        if !wanted { allowed = .allButUpsideDown }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Orientation.allowed
    }
}
