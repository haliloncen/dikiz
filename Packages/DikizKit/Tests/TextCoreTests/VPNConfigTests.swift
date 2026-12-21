import XCTest
@testable import TextCore

/// Every key here is made up.
final class VPNConfigTests: XCTestCase {
    private let mask = VPNConfig.mask

    func testWireGuard() throws {
        let text = "[Interface]\nPrivateKey = fakePRIVATEfakePRIVATEfakePRIVATEfakePRIV0=\nAddress = 10.0.0.2/32\nPostUp = wg set %i peer x preshared-key fakePOSTUPfakePOSTUPfakePOSTUPfakePOSTUPfa0=\n\n[Peer]\nPublicKey = publicPUBLICpublicPUBLICpublicPUBLICpublic0=  # fakeNOTEfakeNOTEfakeNOTEfakeNOTEfakeNOTEfak=\npresharedkey=fakePSKfakePSKfakePSKfakePSKfakePSKfakePSKf=\n#PrivateKey = fakeOLD\nEndpoint = vpn.example.invalid:51820\n"
        let m = try XCTUnwrap(VPNConfig.masked(text))
        XCTAssertEqual(m.kind, .wireGuard)
        XCTAssertFalse(m.text.contains("fake"), m.text)
        XCTAssertEqual(m.count, 5)
        XCTAssertTrue(m.text.contains("PrivateKey = \(mask)\nAddress = 10.0.0.2/32\n"), m.text)
        XCTAssertTrue(m.text.contains("PublicKey = publicPUBLICpublicPUBLICpublicPUBLICpublic0="), m.text)
        XCTAssertTrue(m.text.hasSuffix("#PrivateKey = \(mask)\nEndpoint = vpn.example.invalid:51820\n"), m.text)
        XCTAssertFalse(try XCTUnwrap(VPNConfig.masked(text.replacingOccurrences(of: "\n", with: "\r\n"))).text.contains("fake"))
        XCTAssertFalse(try XCTUnwrap(VPNConfig.masked("[NetDev]\nKind=wireguard\n[WireGuard]\nPrivateKey=fake\n")).text.contains("fake"))
        XCTAssertFalse(try XCTUnwrap(VPNConfig.masked("[wireguard]\nprivate-key=fake\n")).text.contains("fake"))
        let ovpn = try XCTUnwrap(VPNConfig.masked("dev tun\n<tls-auth>\n-----BEGIN OpenVPN Static key V1-----\nfake0123456789abcdef\n-----END OpenVPN Static key V1-----\n</tls-auth>\nverb 3\n"))
        XCTAssertEqual(ovpn.kind, .openVPN)
        XCTAssertFalse(ovpn.text.contains("fake"))
        XCTAssertTrue(ovpn.text.hasSuffix("</tls-auth>\nverb 3\n"))
        XCTAssertNil(VPNConfig.masked("[Interface]\nname = eth0\n"))
        XCTAssertNil(VPNConfig.masked("server {\n  listen 80;\n}\n"))
    }
}
