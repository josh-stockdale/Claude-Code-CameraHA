import SwiftUI
import AVFoundation

struct ContentView: View {

    @EnvironmentObject private var camera:      CameraManager
    @EnvironmentObject private var server:      MJPEGServer
    @EnvironmentObject private var bonjour:     BonjourAdvertiser
    @EnvironmentObject private var orientation: OrientationObserver

    private enum CopiedURL: Equatable { case stream, snapshot, none }

    @State private var showHAConfig  = false
    @State private var copied: CopiedURL = .none
    @State private var panelVisible  = false
    @State private var hideTask: Task<Void, Never>? = nil

    var body: some View {
        ZStack {
            // ── Camera preview fills the entire screen ──────────────────
            if camera.isAuthorized {
                CameraPreviewView(session: camera.session,
                                  rotationAngle: previewRotationAngle,
                                  isMirrored: previewMirrored)
                    .ignoresSafeArea()
            } else if camera.authorizationDenied {
                permissionDeniedView
            } else {
                Color.black.ignoresSafeArea()
                    .overlay(ProgressView().tint(.white))
            }

            // ── Settings panel (auto-hides) ──────────────────────────────
            if panelVisible {
                VStack(spacing: 0) {
                    Spacer()
                    controlPanel
                        .padding()
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // ── Gear icon — always visible in top-right ──────────────────
            VStack {
                HStack {
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            panelVisible.toggle()
                        }
                        if panelVisible { scheduleAutoHide() }
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.title2)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .padding(.trailing, 16)
                }
                .padding(.top, 12)
                Spacer()
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: orientation.videoRotationAngle) { _, angle in
            camera.updateRotationAngle(angle)
        }
        // Start Bonjour as soon as the server is listening
        .onChange(of: server.isRunning) { _, isRunning in
            if isRunning {
                bonjour.advertise(port: server.port)
            } else {
                bonjour.stop()
            }
        }
    }

    // MARK: - Preview helpers

    /// Rotation angle for the on-screen preview.
    /// For the front camera in landscape the sensor is mounted 180° opposite the back
    /// camera, so the two landscape angles must be swapped to avoid an upside-down image.
    private var previewRotationAngle: Double {
        let base = orientation.videoRotationAngle
#if !targetEnvironment(macCatalyst)
        if camera.currentPosition == .front, base == 0 || base == 180 {
            return 180 - base   // 0 ↔ 180
        }
#endif
        return base
    }

    /// Mirror the preview for the front camera so it shows a natural selfie/mirror view.
    private var previewMirrored: Bool {
#if !targetEnvironment(macCatalyst)
        return camera.currentPosition == .front
#else
        return false
#endif
    }

    // MARK: - Auto-hide

    private func scheduleAutoHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.25)) { panelVisible = false }
            }
        }
    }

    // MARK: - Control panel

    private var controlPanel: some View {
        VStack(alignment: .leading, spacing: 14) {

            // Status row
            HStack(spacing: 8) {
                Circle()
                    .fill(server.isRunning ? Color.green : Color.red)
                    .frame(width: 8, height: 8)
                Text(server.isRunning ? "Streaming" : "Stopped")
                    .font(.headline)
                Spacer()
                if server.clientCount > 0 {
                    Label("\(server.clientCount)", systemImage: "person.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if bonjour.isAdvertising {
                    Label("mDNS", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            // Stream URL + copy button
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Stream", systemImage: "video.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(streamURL)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                Spacer()
                Button { copyURL(streamURL) } label: {
                    Image(systemName: copied == .stream ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(copied == .stream ? .green : .accentColor)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Snapshot", systemImage: "camera.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(snapshotURL)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                Spacer()
                Button { copyURL(snapshotURL) } label: {
                    Image(systemName: copied == .snapshot ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(copied == .snapshot ? .green : .accentColor)
                }
                .buttonStyle(.plain)
            }

            Divider()

            // Camera controls
            HStack {
#if targetEnvironment(macCatalyst)
                // On Mac show a device picker
                if !camera.availableDevices.isEmpty {
                    Picker("Camera", selection: $camera.selectedDevice) {
                        ForEach(camera.availableDevices, id: \.uniqueID) { device in
                            Text(device.localizedName)
                                .tag(Optional(device))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)
                }
#else
                // On iOS show front/back toggle button
                Button {
                    camera.switchCamera()
                    scheduleAutoHide()  // reset timer on interaction
                } label: {
                    Label("Toggle Camera", systemImage: "arrow.triangle.2.circlepath.camera")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
#endif
                Spacer()
            }

            // HA config expandable section
            DisclosureGroup(
                isExpanded: $showHAConfig,
                content: {
                    Text(haYAML)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(.top, 4)
                },
                label: {
                    Label("Home Assistant Config", systemImage: "house.fill")
                        .font(.subheadline)
                }
            )
            .onChange(of: showHAConfig) { _, _ in scheduleAutoHide() }

            // Error message
            if let error = server.errorMessage {
                Text("⚠ \(error)")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - Permission denied view

    private var permissionDeniedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("Camera Access Required")
                .font(.title2.bold())
            Text("CameraHA needs camera access to stream video.\nGo to Settings → CameraHA → Camera.")
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .foregroundStyle(.white)
    }

    // MARK: - Helpers

    private var streamURL: String {
        "http://\(localIP):\(server.port)/stream"
    }

    private var localIP: String {
        NetworkUtility.localIPAddress ?? "localhost"
    }

    private var snapshotURL: String {
        "http://\(localIP):\(server.port)/snapshot"
    }

    private var haYAML: String {
        """
        # Option A — Integrations → MJPEG IP Camera  ← recommended
        #   MJPEG URL : \(streamURL)

        # Option B — configuration.yaml
        camera:
          - platform: mjpeg
            name: CameraHA
            mjpeg_url: "\(streamURL)"

        # Option C — Generic Camera (still snapshots only, no live MJPEG)
        #   Integrations → Generic Camera
        #   Still image URL : \(snapshotURL)
        #   Stream URL      : leave empty  ← RTSP only, not MJPEG
        """
    }

    private func copyURL(_ url: String) {
        UIPasteboard.general.string = url
        let which: CopiedURL = (url == streamURL) ? .stream : .snapshot
        withAnimation { copied = which }
        Task {
            try? await Task.sleep(for: .seconds(2))
            await MainActor.run { withAnimation { copied = .none } }
        }
    }
}

// MARK: - Network utility

enum NetworkUtility {
    /// Returns the primary LAN IPv4 address (en0, then any non-loopback interface).
    static var localIPAddress: String? {
        var ifaddrsPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrsPtr) == 0, let head = ifaddrsPtr else { return nil }
        defer { freeifaddrs(ifaddrsPtr) }

        var candidates: [(name: String, ip: String)] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = head

        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let name = String(cString: current.pointee.ifa_name)
            guard let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == sa_family_t(AF_INET),
                  name != "lo0", name != "lo" else { continue }

            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                           &hostname, socklen_t(hostname.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                candidates.append((name, String(cString: hostname)))
            }
        }

        return candidates.first(where: { $0.name == "en0" })?.ip
            ?? candidates.first(where: { $0.name.hasPrefix("en") })?.ip
            ?? candidates.first?.ip
    }
}

#Preview {
    ContentView()
        .environmentObject(CameraManager())
        .environmentObject(MJPEGServer())
        .environmentObject(BonjourAdvertiser())
        .environmentObject(OrientationObserver())
}
