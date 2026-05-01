import Network
import Foundation

/// Local HTTP server on port 8766. Routes requests to BridgeController.
/// Also registers a Bonjour _formcheck._tcp service for automatic discovery.
final class BridgeServer {
    private weak var controller: BridgeController?
    private var listener: NWListener?
    static let port: UInt16 = 8766

    init(controller: BridgeController) {
        self.controller = controller
    }

    func start(onReady: @escaping (String) -> Void) {
        do {
            let params = NWParameters.tcp
            params.includePeerToPeer = true

            // Advertise via Bonjour for automatic discovery by the Mac
            let service = NWListener.Service(
                name: "FormCheckBridge",
                type: "_formcheck._tcp"
            )

            let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!)
            listener.service = service
            self.listener = listener

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                if case .ready = state {
                    let addr = self.localIPAddress() ?? "iphone.local"
                    onReady("http://\(addr):\(Self.port)")
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            listener.start(queue: .global(qos: .userInitiated))
        } catch {
            print("[BridgeServer] start failed: \(error)")
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, _ in
            guard let self, let data, !data.isEmpty else { return }
            let request = String(decoding: data, as: UTF8.self)
            let (method, path) = self.parseRequest(request)
            Task {
                let (status, body) = await self.route(method: method, path: path)
                self.sendResponse(connection: connection, status: status, body: body)
            }
        }
    }

    // MARK: - Routing

    private func route(method: String, path: String) async -> (Int, String) {
        guard let ctrl = controller else { return (503, #"{"error":"controller_unavailable"}"#) }

        switch (method, path) {
        case ("GET", "/status"):
            let hr  = ctrl.currentHeartRate()
            let act = await MainActor.run { ctrl.workoutActive }
            let hrStr = hr.map { String($0) } ?? "null"
            return (200, #"{"status":"ok","workout_active":\#(act),"last_hr":\#(hrStr)}"#)

        case ("POST", "/start_session"):
            await ctrl.handleStartSession()
            return (200, #"{"ok":true}"#)

        case ("POST", "/stop_session"):
            await ctrl.handleStopSession()
            return (200, #"{"ok":true}"#)

        case ("GET", "/heart_rate"):
            let bpm = ctrl.currentHeartRate()
            let val = bpm.map { String($0) } ?? "null"
            return (200, #"{"bpm":\#(val)}"#)

        case ("GET", "/session_data"):
            guard let data = await ctrl.sessionData() else {
                return (200, #"{"error":"not_ready"}"#)
            }
            return (200, jsonString(from: data))

        case ("GET", "/weekly_health"):
            let data = await ctrl.weeklyHealth()
            return (200, jsonString(from: data))

        default:
            return (404, #"{"error":"not_found"}"#)
        }
    }

    // MARK: - HTTP helpers

    private func parseRequest(_ raw: String) -> (String, String) {
        let line = raw.components(separatedBy: "\r\n").first ?? ""
        let parts = line.components(separatedBy: " ")
        return (parts.count > 1 ? parts[0] : "GET",
                parts.count > 1 ? parts[1] : "/")
    }

    private func sendResponse(connection: NWConnection, status: Int, body: String) {
        let bodyData = body.data(using: .utf8) ?? Data()
        let header = "HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var response = header.data(using: .utf8)!
        response.append(bodyData)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func jsonString(from dict: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    private func localIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return nil }
        defer { freeifaddrs(ifaddr) }
        var ptr = ifaddr
        while let ifa = ptr {
            let flags = Int32(ifa.pointee.ifa_flags)
            let family = ifa.pointee.ifa_addr.pointee.sa_family
            if (flags & (IFF_UP | IFF_RUNNING)) != 0,
               family == UInt8(AF_INET),
               let name = String(validatingUTF8: ifa.pointee.ifa_name),
               name == "en0" {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(ifa.pointee.ifa_addr, socklen_t(ifa.pointee.ifa_addr.pointee.sa_len),
                               &hostname, socklen_t(hostname.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    address = String(cString: hostname)
                }
            }
            ptr = ifa.pointee.ifa_next
        }
        return address
    }
}
