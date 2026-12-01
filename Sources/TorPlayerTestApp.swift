import AVFoundation
import SwiftUI

@main
struct TorPlayerTestApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // Before anything is looked up.
        EncryptedDNS.apply()
        CrashReports.shared.start()
        if UserDefaults.standard.bool(forKey: SettingKey.notify) { Notifier.shared.enable() }
        // Video should be heard even with the ringer switch set to silent.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .themed()
                .tint(Brand.violet)
        }
    }
}
