import SwiftUI
import AVFAudio

@main
struct CameraHAApp: App {

    @StateObject private var camera      = CameraManager()
    @StateObject private var server      = MJPEGServer()
    @StateObject private var bonjour     = BonjourAdvertiser()
    @StateObject private var orientation = OrientationObserver()

    private let backgroundAudio = BackgroundAudioKeepAlive()

    /// False until the user checks "Don't show again" and taps Continue.
    /// Initialised directly from UserDefaults so the cover is shown (or not)
    /// on the very first frame without an onAppear flash.
    @State private var showIntro = !UserDefaults.standard.bool(forKey: "hasSeenIntro")

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(camera)
                .environmentObject(server)
                .environmentObject(bonjour)
                .environmentObject(orientation)
                .onAppear(perform: launchServices)
                .onDisappear(perform: stopServices)
                .fullScreenCover(isPresented: $showIntro) {
                    IntroductionView(isPresented: $showIntro)
                }
        }
        // Note: windowStyle(.hiddenTitleBar) and defaultSize are macOS-native-SDK only
        // and are not bridged to Mac Catalyst. Window appearance on Mac is configured
        // via UIKit's UIWindowScene instead (no code change needed for basic operation).
    }

    // MARK: - Service lifecycle

    private func launchServices() {
        // Keep-alive audio (iOS only — on Mac the app stays running naturally)
        backgroundAudio.start()

        // Wire camera frames → MJPEG server
        camera.onFrame = { [weak server] jpeg in
            server?.sendFrame(jpeg)
        }

        // Start camera (requests permission on first launch)
        camera.start()

        // Start HTTP server; Bonjour advertisement is triggered from ContentView
        // via onChange(of: server.isRunning) once the port is confirmed.
        server.start()

        // Keep orientation in sync
        camera.updateRotationAngle(orientation.videoRotationAngle)
    }

    private func stopServices() {
        bonjour.stop()
        server.stop()
        camera.stop()
        backgroundAudio.stop()
    }
}

// MARK: - Background keep-alive (iOS only)

/// Plays a silent audio loop so iOS keeps the process alive when the screen is off.
/// On Mac Catalyst this is a no-op — the app stays alive naturally.
final class BackgroundAudioKeepAlive {

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?

    func start() {
#if !targetEnvironment(macCatalyst)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: .mixWithOthers)
            try session.setActive(true)
        } catch {
            return
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)

        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        engine.connect(player, to: engine.mainMixerNode, format: format)

        // One second of silence — scheduled in a loop
        let frameCount = AVAudioFrameCount(max(1, Int(format.sampleRate)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount
        // Buffer data is zeroed by default → silence

        do {
            try engine.start()
        } catch {
            return
        }

        player.scheduleBuffer(buffer, at: nil, options: .loops)
        player.play()

        self.engine = engine
        self.player = player

        // Also prevent the screen from sleeping while the app is active
        UIApplication.shared.isIdleTimerDisabled = true
#endif
    }

    func stop() {
#if !targetEnvironment(macCatalyst)
        player?.stop()
        engine?.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        UIApplication.shared.isIdleTimerDisabled = false
        engine = nil
        player = nil
#endif
    }
}
