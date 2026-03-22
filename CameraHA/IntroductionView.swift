import SwiftUI

// MARK: - Introduction / onboarding screen

struct IntroductionView: View {

    /// Dismissed by the parent; setting this to false hides the sheet.
    @Binding var isPresented: Bool

    @AppStorage("hasSeenIntro") private var hasSeenIntro = false
    @State private var dontShowAgain = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 0) {

                    // ── App header ───────────────────────────────────────────
                    VStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(Color.white)
                                .frame(width: 90, height: 90)
                                .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                            Image(systemName: "house.fill")
                                .font(.system(size: 44))
                                .foregroundStyle(Color(red: 0.11, green: 0.20, blue: 0.45))
                        }

                        Text("CameraHA")
                            .font(.largeTitle.bold())
                            .foregroundStyle(.white)

                        Text("Local Network Camera Streaming")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 52)
                    .padding(.bottom, 36)

                    // ── Feature cards ────────────────────────────────────────
                    VStack(spacing: 14) {

                        InfoCard(
                            icon: "video.fill",
                            color: .blue,
                            title: "What CameraHA does",
                            content: """
CameraHA turns your iPhone or Mac into a 24/7 IP camera by streaming the live \
camera feed as an MJPEG video server over your local Wi-Fi network.

The stream starts automatically when the app launches and keeps running in the \
background. On iPhone you can toggle between the front and back camera at any time. \
The stream URL and snapshot URL are always visible on the main screen.
"""
                        )

                        InfoCard(
                            icon: "homekit",
                            color: .orange,
                            title: "Home Assistant",
                            content: """
Add CameraHA as a live camera entity in Home Assistant:

1. Open Home Assistant
2. Go to Settings → Integrations
3. Tap Add Integration and search for MJPEG IP Camera
4. Enter the Stream URL shown in the CameraHA main screen

The camera will appear as a live entity in your dashboard and Lovelace cards. \
The snapshot URL can also be used with the Generic Camera integration for \
periodic still-image updates.

Tip: CameraHA advertises itself via Bonjour/mDNS so Home Assistant \
discovers it automatically on the same network.
"""
                        )

                        InfoCard(
                            icon: "eye.fill",
                            color: .purple,
                            title: "MLVisionRemote",
                            content: """
CameraHA works as an external camera source for the MLVisionRemote app:

• Both apps must be connected to the same Wi-Fi network
• CameraHA broadcasts its stream via Bonjour/mDNS automatically
• MLVisionRemote will discover and connect to the stream — no manual \
URL entry required

Start CameraHA first, wait for the green Streaming indicator, then open \
MLVisionRemote and select CameraHA from the camera list.
"""
                        )

                        InfoCard(
                            icon: "antenna.radiowaves.left.and.right",
                            color: .green,
                            title: "Getting started",
                            content: """
• Grant camera permission when prompted on first launch
• The stream starts automatically — look for the green Streaming indicator
• Tap the copy button next to any URL to share it with other apps
• On iPhone, tap Toggle Camera to switch between front and back
• The stream continues running with the screen off
• Port 8080 is used by default — ensure it is reachable on your network
"""
                        )
                    }
                    .padding(.horizontal, 20)

                    // ── Don't show again toggle ──────────────────────────────
                    HStack(spacing: 12) {
                        Image(systemName: dontShowAgain ? "checkmark.square.fill" : "square")
                            .font(.title2)
                            .foregroundStyle(dontShowAgain ? .blue : .secondary)

                        Text("Don't show this again")
                            .foregroundStyle(.white)

                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { dontShowAgain.toggle() }
                    .padding(.horizontal, 24)
                    .padding(.top, 28)
                    .padding(.bottom, 16)

                    // ── Continue button ──────────────────────────────────────
                    Button {
                        if dontShowAgain { hasSeenIntro = true }
                        isPresented = false
                    } label: {
                        Text("Continue")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(.blue)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 48)
                }
            }
        }
    }
}

// MARK: - Info card

private struct InfoCard: View {
    let icon: String
    let color: Color
    let title: String
    let content: String          // 'body' is reserved by the View protocol

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(color)

            Text(content)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(3)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Preview

#Preview {
    IntroductionView(isPresented: .constant(true))
}
