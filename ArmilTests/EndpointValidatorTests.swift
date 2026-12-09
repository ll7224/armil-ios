import XCTest
#if canImport(ArmilCore)
@testable import ArmilCore
#else
@testable import Armil
#endif

final class EndpointValidatorTests: XCTestCase {
    func testAcceptsTailscaleMagicDNSAndNormalizes() throws {
        let ep = try EndpointValidator.validate("  HTTPS://Mac-Studio.Tail1234.TS.NET:443/  ")
        XCTAssertEqual(ep.origin, "https://mac-studio.tail1234.ts.net")
        XCTAssertEqual(ep.scheme, "https")
        XCTAssertEqual(ep.host, "mac-studio.tail1234.ts.net")
        XCTAssertNil(ep.port)
        XCTAssertFalse(ep.isLoopback)
    }

    func testAcceptsTailscaleIPv4AndCustomPort() throws {
        let ep = try EndpointValidator.validate("https://100.64.12.34:8443")
        XCTAssertEqual(ep.origin, "https://100.64.12.34:8443")
        XCTAssertEqual(ep.port, 8443)
        XCTAssertFalse(ep.isLoopback)
    }

    func testAcceptsTailscaleIPv6Literal() throws {
        let ep = try EndpointValidator.validate("https://[fd7a:115c:a1e0::1]")
        XCTAssertEqual(ep.origin, "https://[fd7a:115c:a1e0::1]")
        XCTAssertEqual(ep.host, "fd7a:115c:a1e0::1")
        XCTAssertNil(ep.port)

        let epPort = try EndpointValidator.validate("https://[FD7A:115C:A1E0::1]:9443/")
        XCTAssertEqual(epPort.origin, "https://[fd7a:115c:a1e0::1]:9443")
        XCTAssertEqual(epPort.port, 9443)
    }

    func testAcceptsLoopbackHTTP() throws {
        let ipv4 = try EndpointValidator.validate("http://127.0.0.1:4318")
        XCTAssertEqual(ipv4.origin, "http://127.0.0.1:4318")
        XCTAssertTrue(ipv4.isLoopback)

        let localhost = try EndpointValidator.validate("http://localhost:80/")
        XCTAssertEqual(localhost.origin, "http://localhost")
        XCTAssertTrue(localhost.isLoopback)

        let ipv6 = try EndpointValidator.validate("http://[::1]:4318")
        XCTAssertEqual(ipv6.origin, "http://[::1]:4318")
        XCTAssertTrue(ipv6.isLoopback)
    }

    func testRejectsNonLoopbackHTTP() {
        XCTAssertThrowsError(try EndpointValidator.validate("http://100.64.12.34")) { error in
            XCTAssertEqual(error as? EndpointValidationError, .insecureNonLoopbackHTTP)
        }
        XCTAssertThrowsError(try EndpointValidator.validate("http://mac-studio.tail1234.ts.net")) { error in
            XCTAssertEqual(error as? EndpointValidationError, .insecureNonLoopbackHTTP)
        }
    }

    func testRejectsCredentialsPathQueryAndFragment() {
        XCTAssertThrowsError(try EndpointValidator.validate("https://user:pass@mac-studio.ts.net")) { error in
            XCTAssertEqual(error as? EndpointValidationError, .embeddedCredentialsNotAllowed)
        }
        XCTAssertThrowsError(try EndpointValidator.validate("https://mac-studio.ts.net/api/v1")) { error in
            XCTAssertEqual(error as? EndpointValidationError, .nonEmptyPathNotAllowed)
        }
        XCTAssertThrowsError(try EndpointValidator.validate("https://mac-studio.ts.net?foo=bar")) { error in
            XCTAssertEqual(error as? EndpointValidationError, .queryNotAllowed)
        }
        XCTAssertThrowsError(try EndpointValidator.validate("https://mac-studio.ts.net#section")) { error in
            XCTAssertEqual(error as? EndpointValidationError, .fragmentNotAllowed)
        }
        XCTAssertThrowsError(try EndpointValidator.validate("ftp://mac-studio.ts.net")) { error in
            XCTAssertEqual(error as? EndpointValidationError, .unsupportedScheme("ftp"))
        }
        XCTAssertThrowsError(try EndpointValidator.validate("   ")) { error in
            XCTAssertEqual(error as? EndpointValidationError, .empty)
        }
    }
}
