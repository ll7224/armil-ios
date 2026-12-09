import Foundation
#if canImport(Network)
import Network
#endif

/// Pure, unit-testable snapshot of the device's active network path (`NWPath`).
public struct NetworkPathSnapshot: Equatable, Sendable {
    public enum Status: String, Equatable, Sendable {
        case satisfied
        case unsatisfied
        case requiresConnection
        case unknown
    }

    public enum InterfaceKind: String, Equatable, Sendable {
        case wifi
        case cellular
        case wiredEthernet
        case other
        case none
    }

    public let status: Status
    public let primaryInterface: InterfaceKind
    public let usesVPN: Bool
    public let isExpensive: Bool
    public let isConstrained: Bool
    public let supportsIPv4: Bool
    public let supportsIPv6: Bool
    public let interfaceNames: [String]

    public init(
        status: Status = .unknown,
        primaryInterface: InterfaceKind = .none,
        usesVPN: Bool = false,
        isExpensive: Bool = false,
        isConstrained: Bool = false,
        supportsIPv4: Bool = true,
        supportsIPv6: Bool = false,
        interfaceNames: [String] = []
    ) {
        self.status = status
        self.primaryInterface = primaryInterface
        self.usesVPN = usesVPN
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
        self.supportsIPv4 = supportsIPv4
        self.supportsIPv6 = supportsIPv6
        self.interfaceNames = interfaceNames
    }

    /// Deterministic signature for detecting real interface/tunnel transitions (e.g. Wi-Fi -> Cellular or VPN toggled)
    /// without firing spurious reconnects on identical path callbacks.
    public var transitionSignature: String {
        let sortedNames = interfaceNames.sorted().joined(separator: ",")
        return "\(status.rawValue)|\(primaryInterface.rawValue)|vpn:\(usesVPN)|exp:\(isExpensive)|low:\(isConstrained)|if:\(sortedNames)"
    }

    public var isReachable: Bool {
        status == .satisfied
    }

    /// Concise bilingual summary suitable for ColdLaunchView and HostStatusView badges.
    public func summaryLabel(language: ArmilLanguage) -> String {
        if status == .unsatisfied {
            return language.t("无可用网络", "No Network")
        }
        var parts: [String] = []
        switch primaryInterface {
        case .wifi:
            parts.append("Wi-Fi")
        case .cellular:
            parts.append(language.t("蜂窝网络", "Cellular"))
        case .wiredEthernet:
            parts.append(language.t("有线网络", "Ethernet"))
        case .other:
            parts.append(language.t("隧道网络", "Tunnel"))
        case .none:
            parts.append(language.t("检测中", "Checking"))
        }

        if usesVPN {
            parts.append("VPN")
        }
        if isConstrained {
            parts.append(language.t("低数据模式", "Low Data"))
        }
        return parts.joined(separator: " · ")
    }

    /// Detects whether an interface list contains a VPN / WireGuard / Tailscale tunnel (`utun*`, `ipsec*`, `ppp*`, or `.other`).
    public static func detectVPN(interfaceNames: [String], hasOtherInterface: Bool) -> Bool {
        if hasOtherInterface { return true }
        for name in interfaceNames {
            let lower = name.lowercased()
            if lower.hasPrefix("utun") || lower.hasPrefix("ipsec") || lower.hasPrefix("ppp") {
                return true
            }
        }
        return false
    }
}

/// Evaluates whether a path change warrants resetting pooled URLSession sockets and immediately reconnecting.
public enum NetworkTransitionPolicy {
    public static func shouldResetConnections(from previous: NetworkPathSnapshot, to current: NetworkPathSnapshot) -> Bool {
        guard previous.status != .unknown else { return false }
        guard current.status == .satisfied else { return false }
        return previous.transitionSignature != current.transitionSignature
    }
}

/// Formats `URLError` and networking failures with machine code, failing path, and actionable bilingual hint.
public enum NetworkErrorFormatter {
    public static func format(error: Error, path: String? = nil) -> String {
        let prefix = (path?.isEmpty == false) ? "[\(path!)] " : ""
        if let urlError = error as? URLError {
            let code = urlError.code.rawValue
            let reason: String
            switch urlError.code {
            case .timedOut:
                reason = armilText(
                    "请求超时 (\(code))，蜂窝/VPN 隧道可能拥塞或 Mac 响应较慢",
                    "Request timed out (\(code)) — cellular/VPN tunnel may be congested or Mac is slow to respond"
                )
            case .cannotFindHost, .dnsLookupFailed:
                reason = armilText(
                    "DNS 解析失败 (\(code))，请确认 Tailscale VPN 已开启",
                    "DNS lookup failed (\(code)) — check that Tailscale VPN is active"
                )
            case .cannotConnectToHost:
                reason = armilText(
                    "无法连接到主机 (\(code))，请确认 Mac Core 正在运行",
                    "Cannot connect to host (\(code)) — check that Mac Core is running"
                )
            case .networkConnectionLost:
                reason = armilText(
                    "网络连接中断 (\(code))，网络切换时连接被重置",
                    "Network connection lost (\(code)) — connection reset during interface change"
                )
            case .notConnectedToInternet:
                reason = armilText(
                    "网络不可用 (\(code))，请检查 iOS 蜂窝网络权限或 VPN 状态",
                    "Not connected to Internet (\(code)) — check iOS cellular permission or VPN status"
                )
            case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
                reason = armilText(
                    "TLS 安全握手失败 (\(code))：\(urlError.localizedDescription)",
                    "TLS handshake failed (\(code)): \(urlError.localizedDescription)"
                )
            default:
                reason = "\(urlError.localizedDescription) (\(code))"
            }
            return "\(prefix)\(reason)"
        }
        return "\(prefix)\(error.localizedDescription)"
    }

    /// Returns true if the error is a transient transport failure worth retrying ONCE on a freshly reset URLSession
    /// for idempotent GET requests (covers Wi-Fi -> Cellular stale sockets and cold Tailscale tunnel wake-up).
    public static func isTransientRetryableTransportError(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet, .dnsLookupFailed, .cannotFindHost:
            return true
        default:
            return false
        }
    }
}

/// Live `NWPathMonitor` observer that notifies `AppState` on Wi-Fi / Cellular / VPN path changes.
public final class LiveNetworkPathMonitor: @unchecked Sendable {
    #if canImport(Network)
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "dev.armil.network-path-monitor", qos: .utility)
    private var isStarted = false
    private let lock = NSLock()
    #endif

    public init() {}

    public func start(onUpdate: @escaping @Sendable (NetworkPathSnapshot) -> Void) {
        #if canImport(Network)
        lock.lock()
        if isStarted {
            lock.unlock()
            return
        }
        isStarted = true
        lock.unlock()

        monitor.pathUpdateHandler = { path in
            let snapshot = Self.makeSnapshot(from: path)
            onUpdate(snapshot)
        }
        monitor.start(queue: queue)
        #endif
    }

    public func stop() {
        #if canImport(Network)
        lock.lock()
        guard isStarted else {
            lock.unlock()
            return
        }
        isStarted = false
        lock.unlock()
        monitor.cancel()
        #endif
    }

    #if canImport(Network)
    private static func makeSnapshot(from path: NWPath) -> NetworkPathSnapshot {
        let status: NetworkPathSnapshot.Status
        switch path.status {
        case .satisfied:
            status = .satisfied
        case .unsatisfied:
            status = .unsatisfied
        case .requiresConnection:
            status = .requiresConnection
        @unknown default:
            status = .unknown
        }

        let primary: NetworkPathSnapshot.InterfaceKind
        if path.usesInterfaceType(.wifi) {
            primary = .wifi
        } else if path.usesInterfaceType(.cellular) {
            primary = .cellular
        } else if path.usesInterfaceType(.wiredEthernet) {
            primary = .wiredEthernet
        } else if path.usesInterfaceType(.other) {
            primary = .other
        } else {
            primary = .none
        }

        let names = path.availableInterfaces.map(\.name)
        let usesVPN = NetworkPathSnapshot.detectVPN(
            interfaceNames: names,
            hasOtherInterface: path.usesInterfaceType(.other)
        )

        return NetworkPathSnapshot(
            status: status,
            primaryInterface: primary,
            usesVPN: usesVPN,
            isExpensive: path.isExpensive,
            isConstrained: path.isConstrained,
            supportsIPv4: path.supportsIPv4,
            supportsIPv6: path.supportsIPv6,
            interfaceNames: names
        )
    }
    #endif
}

// MARK: - Step-by-Step Live Connection Diagnostics

public struct ConnectionDiagnosticStep: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let succeeded: Bool
    public let latencyMs: Int
    public let detail: String

    public init(id: String, label: String, succeeded: Bool, latencyMs: Int, detail: String) {
        self.id = id
        self.label = label
        self.succeeded = succeeded
        self.latencyMs = latencyMs
        self.detail = detail
    }
}

public struct ConnectionDiagnosticReport: Equatable, Sendable {
    public let endpointOrigin: String
    public let networkPath: NetworkPathSnapshot
    public let checkedAt: Date
    public let steps: [ConnectionDiagnosticStep]

    public var allPassed: Bool {
        !steps.isEmpty && steps.allSatisfy(\.succeeded)
    }

    public init(
        endpointOrigin: String,
        networkPath: NetworkPathSnapshot,
        checkedAt: Date = Date(),
        steps: [ConnectionDiagnosticStep]
    ) {
        self.endpointOrigin = endpointOrigin
        self.networkPath = networkPath
        self.checkedAt = checkedAt
        self.steps = steps
    }
}

public enum ConnectionDiagnosticsRunner {
    /// Resets connection pools and sequentially probes `/api/v1/health`, `/api/v1/auth/whoami`,
    /// and `/api/v1/cockpit?history=summary&limit=1` so users can pinpoint exact latency or failing step.
    public static func run(
        api: ArmilAPIClientProtocol,
        endpoint: ValidatedEndpoint,
        token: String,
        networkPath: NetworkPathSnapshot
    ) async -> ConnectionDiagnosticReport {
        api.resetConnections(cancelInFlight: true)
        var steps: [ConnectionDiagnosticStep] = []

        // Step 1: Health
        let t1 = Date()
        do {
            let health = try await api.checkHealth(endpoint: endpoint)
            let ms = max(1, Int(Date().timeIntervalSince(t1) * 1000))
            steps.append(
                ConnectionDiagnosticStep(
                    id: "health",
                    label: "GET /api/v1/health",
                    succeeded: true,
                    latencyMs: ms,
                    detail: "OK · v\(health.response.protocolVersion)"
                )
            )
        } catch {
            let ms = max(1, Int(Date().timeIntervalSince(t1) * 1000))
            steps.append(
                ConnectionDiagnosticStep(
                    id: "health",
                    label: "GET /api/v1/health",
                    succeeded: false,
                    latencyMs: ms,
                    detail: error.localizedDescription
                )
            )
        }

        // Step 2: Auth whoami
        let t2 = Date()
        do {
            let identity = try await api.whoAmI(endpoint: endpoint, token: token)
            let ms = max(1, Int(Date().timeIntervalSince(t2) * 1000))
            let host = identity.hostName.isEmpty ? identity.actor : identity.hostName
            steps.append(
                ConnectionDiagnosticStep(
                    id: "whoami",
                    label: "GET /api/v1/auth/whoami",
                    succeeded: true,
                    latencyMs: ms,
                    detail: host
                )
            )
        } catch {
            let ms = max(1, Int(Date().timeIntervalSince(t2) * 1000))
            steps.append(
                ConnectionDiagnosticStep(
                    id: "whoami",
                    label: "GET /api/v1/auth/whoami",
                    succeeded: false,
                    latencyMs: ms,
                    detail: error.localizedDescription
                )
            )
        }

        // Step 3: Lightweight Cockpit snapshot (limit=1)
        let t3 = Date()
        do {
            let snapshot = try await api.fetchCockpit(endpoint: endpoint, token: token, limit: 1)
            let ms = max(1, Int(Date().timeIntervalSince(t3) * 1000))
            steps.append(
                ConnectionDiagnosticStep(
                    id: "cockpit",
                    label: "GET /api/v1/cockpit?limit=1",
                    succeeded: true,
                    latencyMs: ms,
                    detail: armilText("\(snapshot.sessions.count) 个会话", "\(snapshot.sessions.count) sessions")
                )
            )
        } catch {
            let ms = max(1, Int(Date().timeIntervalSince(t3) * 1000))
            steps.append(
                ConnectionDiagnosticStep(
                    id: "cockpit",
                    label: "GET /api/v1/cockpit?limit=1",
                    succeeded: false,
                    latencyMs: ms,
                    detail: error.localizedDescription
                )
            )
        }

        return ConnectionDiagnosticReport(
            endpointOrigin: endpoint.origin,
            networkPath: networkPath,
            steps: steps
        )
    }
}
