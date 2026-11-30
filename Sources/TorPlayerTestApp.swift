import AVFoundation
import SwiftUI

@main
struct TorPlayerTestApp: App {
    init() {
        // Video should be heard even with the ringer switch set to silent.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(Brand.violet)
        }
    }
}
