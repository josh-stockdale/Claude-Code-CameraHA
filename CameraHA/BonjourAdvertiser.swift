import Foundation

/// Advertises the MJPEG HTTP server on the local network via Bonjour (_http._tcp).
/// Home Assistant's mDNS browser can discover the service; the stream URL is in the TXT record.
final class BonjourAdvertiser: NSObject, ObservableObject, NetServiceDelegate {

    @Published private(set) var isAdvertising = false

    private var service: NetService?

    /// Start advertising the given port under the service name "CameraHA".
    func advertise(port: UInt16, name: String = "CameraHA") {
        stop()
        let netService = NetService(
            domain: "local.",
            type: "_http._tcp.",
            name: name,
            port: Int32(port)
        )
        netService.setTXTRecord(
            NetService.data(fromTXTRecord: [
                "path":     Data("/stream".utf8),
                "app":      Data("CameraHA".utf8),
                "platform": Data("ios".utf8),
            ])
        )
        netService.delegate = self
        netService.publish()
        service = netService
    }

    func stop() {
        service?.stop()
        service = nil
        isAdvertising = false
    }

    // MARK: - NetServiceDelegate

    func netServiceDidPublish(_ sender: NetService) {
        DispatchQueue.main.async { self.isAdvertising = true }
    }

    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        DispatchQueue.main.async { self.isAdvertising = false }
    }

    func netServiceDidStop(_ sender: NetService) {
        DispatchQueue.main.async { self.isAdvertising = false }
    }
}
