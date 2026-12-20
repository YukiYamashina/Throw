import Foundation
import Network
import os

final class StreamClient: @unchecked Sendable {
    enum State: Sendable {
        case connecting
        case ready
        case failed(String)
        case cancelled
    }

    private let queue = DispatchQueue(label: "local.throw.stream-client", qos: .userInteractive)
    private var connection: NWConnection?
    private let pendingLock = OSAllocatedUnfairLock(initialState: 0)
    private let maxPendingFrames = 4

    var onStateChange: (@Sendable (State) -> Void)?
    var onFrameDropped: (@Sendable () -> Void)?

    func connect(endpoint: NWEndpoint) {
        disconnect()
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        let params = NWParameters(tls: nil, tcp: tcp)
        params.serviceClass = .interactiveVideo

        let conn = NWConnection(to: endpoint, using: params)
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .preparing, .setup:
                self.onStateChange?(.connecting)
            case .ready:
                self.onStateChange?(.ready)
            case .waiting(let error):
                self.onStateChange?(.failed(error.localizedDescription))
            case .failed(let error):
                self.onStateChange?(.failed(error.localizedDescription))
            case .cancelled:
                self.onStateChange?(.cancelled)
            @unknown default:
                break
            }
        }
        conn.start(queue: queue)
        self.connection = conn
    }

    func connect(host: String, port: UInt16 = ThrowProtocol.defaultPort) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            onStateChange?(.failed("Invalid port \(port)"))
            return
        }
        connect(endpoint: .hostPort(host: NWEndpoint.Host(host), port: nwPort))
    }

    func sendControl(_ data: Data) {
        guard let conn = connection else { return }
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    func sendVideoFrame(_ data: Data, isKeyframe: Bool) {
        guard let conn = connection else { return }
        let shouldSend = pendingLock.withLock { count -> Bool in
            if !isKeyframe && count >= maxPendingFrames {
                return false
            }
            count += 1
            return true
        }
        guard shouldSend else {
            onFrameDropped?()
            return
        }
        conn.send(content: data, completion: .contentProcessed { [weak self] _ in
            self?.pendingLock.withLock { count in
                count = max(0, count - 1)
            }
        })
    }

    func sendAudio(_ data: Data) {
        guard let conn = connection else { return }
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    func disconnect() {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        pendingLock.withLock { $0 = 0 }
    }
}
