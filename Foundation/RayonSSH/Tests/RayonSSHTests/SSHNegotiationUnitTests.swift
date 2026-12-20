//
//  SSHNegotiationUnitTests.swift
//  RayonSSHTests
//

@preconcurrency import Citadel
import NIOCore
import NIOPosix
@testable import NIOSSH
@testable import RayonSSH
import XCTest

final class SSHNegotiationUnitTests: XCTestCase {
    func testGCMAcceptsEtMOnlyPeer() {
        XCTAssertNoThrow(try negotiate(cipher: "aes256-gcm@openssh.com", mac: "hmac-sha2-512-etm@openssh.com"))
    }

    func testCTRRequiresACommonMAC() {
        XCTAssertThrowsError(try negotiate(cipher: "aes128-ctr", mac: "hmac-sha2-512-etm@openssh.com")) { error in
            XCTAssertEqual((error as? NIOSSHError)?.type, .keyExchangeNegotiationFailure)
        }
        XCTAssertNoThrow(try negotiate(cipher: "aes128-ctr", mac: "hmac-sha2-512"))
    }

    private func negotiate(cipher: Substring, mac: Substring) throws {
        let auth = SSHCredentialAuthenticator(username: "rayon", offer: .password(.init(password: "test")))
        var client = SSHKeyExchangeStateMachine(
            allocator: ByteBufferAllocator(),
            loop: MultiThreadedEventLoopGroup.singleton.next(),
            role: .client(.init(userAuthDelegate: auth, serverAuthDelegate: SSHHostKeyValidator.acceptAnything())),
            remoteVersion: Constants.version,
            keyExchangeAlgorithms: SSHKeyExchangeStateMachine.bundledKeyExchangeImplementations,
            transportProtectionSchemes: [AES256GCMOpenSSHTransportProtection.self, AES128CTR.self],
            previousSessionIdentifier: nil
        )
        let clientMessage = client.createKeyExchangeMessage()
        client.send(keyExchange: clientMessage)
        var message = clientMessage
        message.keyExchangeAlgorithms = ["ecdh-sha2-nistp384"]
        message.serverHostKeyAlgorithms = ["ecdsa-sha2-nistp384"]
        message.encryptionAlgorithmsClientToServer = [cipher]
        message.encryptionAlgorithmsServerToClient = [cipher]
        message.macAlgorithmsClientToServer = [mac]
        message.macAlgorithmsServerToClient = [mac]
        let reply = try client.handle(keyExchange: message)
        XCTAssertNotNil(reply)
    }
}
