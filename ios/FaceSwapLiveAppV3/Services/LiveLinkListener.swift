import Foundation
import Network

/// Listens for Live Link Face packets from a second iPhone and turns each
/// valid one into a pose. No face data is ever sent. A short local lookup
/// runs while listening so iOS will actually deliver the incoming packets;
/// that lookup is what can show the Local Network prompt on this phone.
///
/// Every Network-framework call runs on this actor's own serial queue, which
/// is also the queue the listener and its flows call back on.
actor LiveLinkListener {
    private let queue = DispatchSerialQueue(label: "com.app.facetracking.livelink", qos: .userInteractive)

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    nonisolated static let bonjourServiceType = "_kwlink._udp"

    nonisolated let events: AsyncStream<FaceSourceEvent>
    private let sink: AsyncStream<FaceSourceEvent>.Continuation

    private var listener: NWListener?
    private var flows: [ObjectIdentifier: NWConnection] = [:]
    private var flowEndpoints: [ObjectIdentifier: String] = [:]
    private var permissionBrowser: NWBrowser?
    private var port: UInt16 = LiveLinkFacePacket.defaultPort
    /// False after iOS refused the Bonjour advertisement (NoAuth): the plain
    /// UDP socket keeps working for a sender that has this phone's address typed in.
    private var advertise = true

    init() {
        let (stream, continuation) = AsyncStream<FaceSourceEvent>.makeStream(bufferingPolicy: .bufferingNewest(32))
        events = stream
        sink = continuation
    }

    /// Binds `port` for UDP. A port that cannot be bound is reported through
    /// `events` as `portUnavailable`.
    func start(port: UInt16) {
        advertise = true
        bind(port: port)
    }

    private func bind(port: UInt16) {
        stop()
        self.port = port

        guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
            sink.yield(.portUnavailable(port: port))
            return
        }

        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true

        let newListener: NWListener
        do {
            newListener = try NWListener(using: parameters, on: endpointPort)
        } catch {
            sink.yield(.portUnavailable(port: port))
            return
        }

        if advertise {
            newListener.service = NWListener.Service(type: Self.bonjourServiceType)
        }
        newListener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            self.assumeIsolated { $0.listenerChanged(state) }
        }
        newListener.newConnectionHandler = { [weak self] flow in
            guard let self else { return }
            self.assumeIsolated { $0.accept(flow) }
        }

        listener = newListener
        newListener.start(queue: queue)
        primeLocalNetworkPermission()
    }

    /// Closes the port, the permission lookup and every sender flow.
    func stop() {
        permissionBrowser?.stateUpdateHandler = nil
        permissionBrowser?.cancel()
        permissionBrowser = nil
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        for flow in flows.values {
            flow.stateUpdateHandler = nil
            flow.cancel()
        }
        flows.removeAll()
        flowEndpoints.removeAll()
    }

    // MARK: - Listener

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            sink.yield(.listening(port: port))
        case .waiting(let error):
            if Self.isPolicyDenied(error) {
                sink.yield(.localNetworkPermission(.denied))
            }
        case .failed(let error):
            if case .posix(let code) = error, code == .EADDRINUSE {
                sink.yield(.portUnavailable(port: port))
            } else if advertise, Self.isAuthRefusal(error) {
                // iOS refused the Bonjour advertisement. Report the real cause
                // and rebind plain UDP so typed-in addresses still deliver.
                sink.yield(.localNetworkPermission(.denied))
                advertise = false
                listener = nil
                bind(port: port)
                return
            } else {
                sink.yield(.failed(error.localizedDescription))
            }
            listener = nil
        case .setup, .cancelled:
            break
        @unknown default:
            break
        }
    }

    // MARK: - Sender flows

    /// UDP hands each distinct sender to us as its own flow; every one is
    /// read until it fails or the listener stops.
    private func accept(_ flow: NWConnection) {
        let id = ObjectIdentifier(flow)
        flows[id] = flow
        let endpointText = Self.describeEndpoint(flow.endpoint)
        if let endpointText {
            flowEndpoints[id] = endpointText
        }
        sink.yield(.flowCountChanged(count: flows.count, latestEndpoint: endpointText))
        flow.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            self.assumeIsolated { $0.flowChanged(id, state: state) }
        }
        flow.start(queue: queue)
        receive(on: id)
    }

    private func flowChanged(_ id: ObjectIdentifier, state: NWConnection.State) {
        switch state {
        case .failed, .cancelled:
            drop(id)
        default:
            break
        }
    }

    private func receive(on id: ObjectIdentifier) {
        guard let flow = flows[id] else { return }
        flow.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            self.assumeIsolated { $0.received(data, error: error, on: id) }
        }
    }

    private func received(_ data: Data?, error: NWError?, on id: ObjectIdentifier) {
        let remoteEndpoint = flowEndpoints[id]
        if let data {
            do {
                let decoded = try LiveLinkFacePacket.decodeWithLayout(data)
                let packet = decoded.packet
                let pose = packet.pose(timestamp: FaceClock.now())
                let fps: Double?
                if packet.frameRateDenominator > 0, packet.frameRateNumerator > 0 {
                    let rate = Double(packet.frameRateNumerator) / Double(packet.frameRateDenominator)
                    fps = rate.isFinite && rate > 0 ? rate : nil
                } else {
                    fps = nil
                }
                let wire = LiveLinkPacketWireMetadata(
                    layout: decoded.layout.rawValue,
                    byteCount: data.count,
                    version: LiveLinkFacePacket.supportedVersion,
                    deviceID: packet.deviceID,
                    subjectName: packet.subjectName,
                    frameNumber: packet.frameNumber,
                    subFrame: packet.subFrame,
                    frameRateNumerator: packet.frameRateNumerator,
                    frameRateDenominator: packet.frameRateDenominator,
                    nominalFps: fps,
                    describesFace: packet.describesFace,
                    includesHeadPose: packet.includesHeadPose,
                    remoteEndpoint: remoteEndpoint
                )
                sink.yield(.pose(pose, sender: packet.subjectName, senderTime: packet.qualifiedSeconds, wire: wire))
            } catch let decodeError as LiveLinkFacePacket.DecodeError {
                sink.yield(.packetRejected(
                    PacketRejection(decodeError),
                    byteCount: data.count,
                    versionByte: data.first,
                    remoteEndpoint: remoteEndpoint
                ))
            } catch {
                sink.yield(.packetRejected(
                    .unrecognizedLayout,
                    byteCount: data.count,
                    versionByte: data.first,
                    remoteEndpoint: remoteEndpoint
                ))
            }
        }
        if error != nil {
            drop(id)
        } else if flows[id] != nil {
            receive(on: id)
        }
    }

    private func drop(_ id: ObjectIdentifier) {
        guard let flow = flows.removeValue(forKey: id) else { return }
        flowEndpoints.removeValue(forKey: id)
        flow.stateUpdateHandler = nil
        flow.cancel()
        sink.yield(.flowCountChanged(count: flows.count, latestEndpoint: flowEndpoints.values.first))
    }

    /// A Bonjour browse is the documented way to surface the Local Network
    /// prompt. It does not send a face packet, and Live Link Face cannot
    /// discover this phone through it — the address is still typed in there.
    private func primeLocalNetworkPermission() {
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(
            for: .bonjour(type: "_facelive-listen._udp", domain: nil),
            using: parameters
        )
        sink.yield(.localNetworkPermission(.prompting))
        browser.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            self.assumeIsolated { $0.browserChanged(state) }
        }
        browser.start(queue: queue)
        permissionBrowser = browser
    }

    private func browserChanged(_ state: NWBrowser.State) {
        switch state {
        case .ready:
            sink.yield(.localNetworkPermission(.granted))
        case .waiting(let error):
            if Self.isPolicyDenied(error) {
                sink.yield(.localNetworkPermission(.denied))
            } else {
                sink.yield(.localNetworkPermission(.prompting))
            }
        case .failed(let error):
            if Self.isPolicyDenied(error) || Self.isAuthRefusal(error) {
                sink.yield(.localNetworkPermission(.denied))
            } else {
                sink.yield(.localNetworkPermission(.failed))
            }
        case .setup, .cancelled:
            break
        @unknown default:
            break
        }
    }

    nonisolated static func isLocalNetworkPolicyDenied(_ error: NWError) -> Bool {
        isPolicyDenied(error)
    }

    private nonisolated static func isPolicyDenied(_ error: NWError) -> Bool {
        if case .dns(let code) = error, Int32(code) == -65570 {
            return true
        }
        let text = String(describing: error)
        return text.contains("-65570") || text.localizedCaseInsensitiveContains("PolicyDenied")
    }

    /// kDNSServiceErr_NoAuth (-65555): iOS refused Bonjour for this app,
    /// in practice because Local Network access is off for it.
    nonisolated static func isAuthRefusal(_ error: NWError) -> Bool {
        if case .dns(let code) = error, Int32(code) == -65555 { return true }
        let text = String(describing: error)
        return text.contains("-65555") || text.contains("NoAuth")
    }

    private nonisolated static func describeEndpoint(_ endpoint: NWEndpoint) -> String? {
        switch endpoint {
        case .hostPort(let host, let port):
            return "\(host):\(port)"
        default:
            return String(describing: endpoint)
        }
    }
}
