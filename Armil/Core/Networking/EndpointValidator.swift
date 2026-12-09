import Foundation

public enum EndpointValidationError: Error, Equatable, LocalizedError, Sendable {
    case empty
    case malformedURL
    case unsupportedScheme(String)
    case insecureNonLoopbackHTTP
    case missingHost
    case embeddedCredentialsNotAllowed
    case nonEmptyPathNotAllowed
    case queryNotAllowed
    case fragmentNotAllowed

    public var errorDescription: String? {
        switch self {
        case .empty:
            return "Host endpoint cannot be empty."
        case .malformedURL:
            return "Enter a valid origin URL (e.g. https://mac-studio.tail1234.ts.net)."
        case .unsupportedScheme(let scheme):
            return "Unsupported URL scheme '\(scheme)'. Use https://."
        case .insecureNonLoopbackHTTP:
            return "Only https:// is allowed for remote hosts. Plain http:// is limited to loopback (127.0.0.1, localhost, [::1])."
        case .missingHost:
            return "Host endpoint must include a hostname or IP address."
        case .embeddedCredentialsNotAllowed:
            return "Embedded credentials (user:pass@) are not allowed in the host endpoint."
        case .nonEmptyPathNotAllowed:
            return "Host endpoint must be a bare origin without a path."
        case .queryNotAllowed:
            return "Query strings are not allowed in the host endpoint."
        case .fragmentNotAllowed:
            return "URL fragments (#...) are not allowed in the host endpoint."
        }
    }
}

public struct ValidatedEndpoint: Equatable, Hashable, Codable, Sendable {
    public let origin: String
    public let scheme: String
    public let host: String
    public let port: Int?
    public let isLoopback: Bool

    public var url: URL {
        URL(string: origin)!
    }

    public init(origin: String, scheme: String, host: String, port: Int?, isLoopback: Bool) {
        self.origin = origin
        self.scheme = scheme
        self.host = host
        self.port = port
        self.isLoopback = isLoopback
    }
}

public enum EndpointValidator {
    /// Strictly validates and normalizes a canonical origin URL for Armil.
    ///
    /// Rules (`docs/SPEC.md` §1.3):
    /// - Accepts ONLY `https://` origins OR loopback `http://127.0.0.1`, `http://localhost`, `http://[::1]`.
    /// - Supports Tailscale MagicDNS (`https://mac-studio.tail1234.ts.net`), Tailscale IPv4 (`https://100.x.y.z`),
    ///   and Tailscale IPv6 literals (`https://[fd7a:115c:a1e0::1]`).
    /// - Rejects embedded credentials (`user:pass@`), non-empty paths, query strings, and fragments.
    /// - Returns normalized canonical `origin` without trailing slash or default port.
    public static func validate(_ rawInput: String) throws -> ValidatedEndpoint {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw EndpointValidationError.empty
        }

        // Reject raw query/fragment markers even when empty (e.g. "https://host?" or "https://host#")
        if trimmed.contains("?") {
            throw EndpointValidationError.queryNotAllowed
        }
        if trimmed.contains("#") {
            throw EndpointValidationError.fragmentNotAllowed
        }

        // Check scheme presence explicitly so we don't accidentally parse relative paths
        guard let schemeRange = trimmed.range(of: "://") else {
            throw EndpointValidationError.malformedURL
        }

        let rawScheme = String(trimmed[..<schemeRange.lowerBound]).lowercased()
        guard rawScheme == "https" || rawScheme == "http" else {
            throw EndpointValidationError.unsupportedScheme(rawScheme)
        }

        // Reject raw userinfo '@' in authority before path
        let afterScheme = String(trimmed[schemeRange.upperBound...])
        let authorityPart: String
        let pathPart: String
        if let slashIndex = afterScheme.firstIndex(of: "/") {
            authorityPart = String(afterScheme[..<slashIndex])
            pathPart = String(afterScheme[slashIndex...])
        } else {
            authorityPart = afterScheme
            pathPart = ""
        }

        if authorityPart.contains("@") {
            throw EndpointValidationError.embeddedCredentialsNotAllowed
        }

        if !pathPart.isEmpty && pathPart != "/" {
            throw EndpointValidationError.nonEmptyPathNotAllowed
        }

        // Strip trailing single slash before URLComponents parsing
        let normalizedInput = pathPart == "/"
            ? "\(rawScheme)://\(authorityPart)"
            : "\(rawScheme)://\(authorityPart)"

        guard let components = URLComponents(string: normalizedInput) else {
            throw EndpointValidationError.malformedURL
        }

        if components.user != nil || components.password != nil {
            throw EndpointValidationError.embeddedCredentialsNotAllowed
        }

        if components.query != nil {
            throw EndpointValidationError.queryNotAllowed
        }

        if components.fragment != nil {
            throw EndpointValidationError.fragmentNotAllowed
        }

        guard let rawHost = components.host, !rawHost.isEmpty else {
            throw EndpointValidationError.missingHost
        }

        // Across Apple OS versions, URLComponents.host may either strip or preserve brackets around IPv6 literals.
        let normalizedRawHost = rawHost.lowercased()
        let lowerHost: String
        if normalizedRawHost.hasPrefix("[") && normalizedRawHost.hasSuffix("]") {
            lowerHost = String(normalizedRawHost.dropFirst().dropLast())
        } else {
            lowerHost = normalizedRawHost
        }
        let isIPv6 = lowerHost.contains(":")

        if isIPv6 {
            // Ensure the original authority explicitly bracketed the IPv6 literal
            guard authorityPart.hasPrefix("[") else {
                throw EndpointValidationError.malformedURL
            }
        }

        let isLoopback = isLoopbackHost(lowerHost)
        if rawScheme == "http" && !isLoopback {
            throw EndpointValidationError.insecureNonLoopbackHTTP
        }

        // Validate explicit port range if provided
        let explicitPort: Int?
        if let port = components.port {
            guard (1...65535).contains(port) else {
                throw EndpointValidationError.malformedURL
            }
            if (rawScheme == "https" && port == 443) || (rawScheme == "http" && port == 80) {
                explicitPort = nil
            } else {
                explicitPort = port
            }
        } else {
            explicitPort = nil
        }

        let formattedHost = isIPv6 ? "[\(lowerHost)]" : lowerHost
        let portSuffix = explicitPort.map { ":\($0)" } ?? ""
        let origin = "\(rawScheme)://\(formattedHost)\(portSuffix)"

        guard URL(string: origin) != nil else {
            throw EndpointValidationError.malformedURL
        }

        return ValidatedEndpoint(
            origin: origin,
            scheme: rawScheme,
            host: lowerHost,
            port: explicitPort,
            isLoopback: isLoopback
        )
    }

    private static func isLoopbackHost(_ host: String) -> Bool {
        if host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "0:0:0:0:0:0:0:1" {
            return true
        }
        return false
    }
}
