import Foundation

public enum EndpointValidationError: Error, Equatable, LocalizedError, Sendable {
    case empty
    case malformedURL
    case unsupportedScheme(String)
    case insecureNonLoopbackHTTP
    case httpsRequired
    case missingHost
    case embeddedCredentialsNotAllowed
    case nonEmptyPathNotAllowed
    case invalidPathPrefix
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
        case .httpsRequired:
            return "Only https:// host endpoints are allowed."
        case .missingHost:
            return "Host endpoint must include a hostname or IP address."
        case .embeddedCredentialsNotAllowed:
            return "Embedded credentials (user:pass@) are not allowed in the host endpoint."
        case .nonEmptyPathNotAllowed:
            return "Host endpoint must be a bare origin without a path."
        case .invalidPathPrefix:
            return "Host endpoint contains an invalid path prefix."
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
    public let pathPrefix: String
    public let isLoopback: Bool

    public var baseOrigin: String {
        let formattedHost = host.contains(":") ? "[\(host)]" : host
        let portSuffix = port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(formattedHost)\(portSuffix)"
    }

    public var compactDisplayHost: String {
        let formattedHost = host.contains(":") ? "[\(host)]" : host
        let portSuffix = port.map { ":\($0)" } ?? ""
        return "\(formattedHost)\(portSuffix)\(pathPrefix)"
    }

    public var url: URL {
        URL(string: origin)!
    }

    public init(
        origin: String,
        scheme: String,
        host: String,
        port: Int?,
        isLoopback: Bool,
        pathPrefix: String = ""
    ) {
        self.origin = origin
        self.scheme = scheme
        self.host = host
        self.port = port
        self.pathPrefix = pathPrefix
        self.isLoopback = isLoopback
    }

    enum CodingKeys: String, CodingKey {
        case origin, scheme, host, port, pathPrefix, isLoopback
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        origin = try c.decode(String.self, forKey: .origin)
        scheme = try c.decode(String.self, forKey: .scheme)
        host = try c.decode(String.self, forKey: .host)
        port = try c.decodeIfPresent(Int.self, forKey: .port)
        pathPrefix = try c.decodeIfPresent(String.self, forKey: .pathPrefix) ?? ""
        isLoopback = try c.decode(Bool.self, forKey: .isLoopback)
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
        try validate(rawInput, requireHTTPS: false, allowPathPrefix: false)
    }

    /// Strict multi-host trust-anchor endpoint normalization (`MH-IOS-01`):
    /// - Accepts ONLY `https://` endpoints (rejects plain `http://` and all other schemes).
    /// - Rejects embedded credentials (`user:pass@`), query strings, and fragments.
    /// - Strips trailing slashes and default `:443` port.
    /// - Preserves valid path prefixes (e.g. `/armil`), rejecting traversal (`..`/`.`), double slashes (`//`), or backslashes.
    public static func normalizeHostEndpoint(_ rawInput: String) throws -> ValidatedEndpoint {
        try validate(rawInput, requireHTTPS: true, allowPathPrefix: true)
    }

    /// Permissive validator used only when migrating/loading previously stored endpoints that may include
    /// either a valid HTTPS path prefix or a legacy local loopback HTTP origin.
    public static func validateStoredEndpoint(_ rawInput: String) throws -> ValidatedEndpoint {
        try validate(rawInput, requireHTTPS: false, allowPathPrefix: true)
    }

    public static func validate(
        _ rawInput: String,
        requireHTTPS: Bool,
        allowPathPrefix: Bool
    ) throws -> ValidatedEndpoint {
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
        if requireHTTPS {
            if rawScheme == "http" {
                throw EndpointValidationError.httpsRequired
            }
            guard rawScheme == "https" else {
                throw EndpointValidationError.unsupportedScheme(rawScheme)
            }
        } else {
            guard rawScheme == "https" || rawScheme == "http" else {
                throw EndpointValidationError.unsupportedScheme(rawScheme)
            }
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

        let normalizedPathPrefix: String
        if !pathPart.isEmpty && pathPart != "/" {
            guard allowPathPrefix else {
                throw EndpointValidationError.nonEmptyPathNotAllowed
            }
            normalizedPathPrefix = try validateAndNormalizePathPrefix(pathPart)
        } else {
            normalizedPathPrefix = ""
        }

        let authorityOnlyInput = "\(rawScheme)://\(authorityPart)"

        guard let components = URLComponents(string: authorityOnlyInput) else {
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
        let origin = "\(rawScheme)://\(formattedHost)\(portSuffix)\(normalizedPathPrefix)"

        guard URL(string: origin) != nil else {
            throw EndpointValidationError.malformedURL
        }

        return ValidatedEndpoint(
            origin: origin,
            scheme: rawScheme,
            host: lowerHost,
            port: explicitPort,
            isLoopback: isLoopback,
            pathPrefix: normalizedPathPrefix
        )
    }

    private static func validateAndNormalizePathPrefix(_ rawPath: String) throws -> String {
        guard rawPath.hasPrefix("/") else {
            throw EndpointValidationError.invalidPathPrefix
        }
        if rawPath.contains("\\") || rawPath.contains("\0") {
            throw EndpointValidationError.invalidPathPrefix
        }
        let lower = rawPath.lowercased()
        if lower.contains("%2f") || lower.contains("%5c") || lower.contains("%00") {
            throw EndpointValidationError.invalidPathPrefix
        }
        if rawPath.rangeOfCharacter(from: .whitespacesAndNewlines) != nil ||
            rawPath.rangeOfCharacter(from: .controlCharacters) != nil {
            throw EndpointValidationError.invalidPathPrefix
        }

        // Strip trailing slashes only (reject internal double slashes like /a//b)
        var stripped = rawPath
        while stripped.count > 1 && stripped.hasSuffix("/") {
            stripped.removeLast()
        }
        if stripped == "/" {
            return ""
        }
        if stripped.contains("//") {
            throw EndpointValidationError.invalidPathPrefix
        }

        let segments = stripped.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        for seg in segments {
            if seg.isEmpty || seg == "." || seg == ".." {
                throw EndpointValidationError.invalidPathPrefix
            }
            let decoded = String(seg).removingPercentEncoding ?? String(seg)
            if decoded == "." || decoded == ".." || decoded.contains("/") || decoded.contains("\\") {
                throw EndpointValidationError.invalidPathPrefix
            }
        }
        return stripped
    }

    private static func isLoopbackHost(_ host: String) -> Bool {
        if host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "0:0:0:0:0:0:0:1" {
            return true
        }
        return false
    }
}
