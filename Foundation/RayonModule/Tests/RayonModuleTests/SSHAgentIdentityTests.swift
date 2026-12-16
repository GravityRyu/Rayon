//
//  SSHAgentIdentityTests.swift
//  RayonModuleTests
//
//  An SSH Agent identity signs in through the session's agent.
//

#if os(macOS)
    @testable import RayonModule
    import RayonSSH
    import XCTest

    final class SSHAgentIdentityTests: XCTestCase {
        func testAnAgentIdentityUsesTheSessionsAgent() throws {
            var identity = RDIdentity(username: "deploy")
            identity.useSSHAgent = true
            // The process environment is left alone: Ghostty reads it on other threads.
            let credentials = try identity.sshCredentials(environment: ["SSH_AUTH_SOCK": "/tmp/rayon-test-agent.sock"])
            guard case let .agent(agent) = credentials.first, credentials.count == 1 else {
                return XCTFail("\(credentials)")
            }
            XCTAssertEqual(agent.socketPath, "/tmp/rayon-test-agent.sock")
            XCTAssertThrowsError(try identity.sshCredentials(environment: [:])) { error in
                XCTAssertTrue(error.localizedDescription.contains("SSH_AUTH_SOCK"), error.localizedDescription)
            }
        }

        func testSecretiveUsesItsSocketEvenWithADifferentSessionAgent() throws {
            let original = RDIdentity(username: "deploy", useSSHAgent: true)
            var draft = IdentityDraft(original)
            draft.useSecretive = true
            XCTAssertTrue(draft.differs(from: original))
            let identity = draft.apply(to: original)
            XCTAssertTrue(IdentityDraft(identity).useSecretive)
            let credentials = try identity.sshCredentials(environment: ["SSH_AUTH_SOCK": "/tmp/rayon-test-agent.sock"])
            guard case let .agent(agent) = credentials.first, credentials.count == 1 else {
                return XCTFail("\(credentials)")
            }
            XCTAssertEqual(agent.socketPath, NSHomeDirectory() + "/Library/Containers/com.maxgoedjen.Secretive.SecretAgent/Data/socket.ssh")
            XCTAssertNotEqual(
                SSHConnectionPool.secretsFingerprint([], [original]),
                SSHConnectionPool.secretsFingerprint([], [identity])
            )

            draft.useSecretive = false
            XCTAssertTrue(draft.differs(from: identity))
            XCTAssertEqual(draft.apply(to: identity), original)

            draft.useSecretive = true
            draft.method = .password
            draft.password = "example"
            let passwordIdentity = draft.apply(to: identity)
            XCTAssertFalse(passwordIdentity.useSSHAgent)
            XCTAssertNil(passwordIdentity.useSecretive)
        }

        func testSecretivePublicKeyIsOptionalAndValidated() throws {
            var identity = RDIdentity(username: "deploy", useSSHAgent: true)
            identity.useSecretive = true
            var draft = IdentityDraft(identity)
            XCTAssertTrue(draft.isValid)
            draft.secretivePublicKey = "ecdsa-sha2-nistp256 malformed"
            XCTAssertFalse(draft.isValid)
            var invalid = identity
            invalid.publicKey = draft.secretivePublicKey
            XCTAssertThrowsError(try invalid.sshCredentials())

            let publicKey = RDIdentity.generateEd25519KeyPair(comment: "sample").publicKey
            draft.secretivePublicKey = "\(publicKey)\n\(publicKey)"
            XCTAssertFalse(draft.isValid)
            draft.secretivePublicKey = "  \(publicKey)\n"
            XCTAssertTrue(draft.isValid)
            let selected = draft.apply(to: identity)
            let canonical = publicKey.split(separator: " ").prefix(2).joined(separator: " ")
            XCTAssertEqual(selected.publicKey, canonical)
            XCTAssertEqual(IdentityDraft(selected).secretivePublicKey, canonical)
            XCTAssertNotEqual(
                SSHConnectionPool.secretsFingerprint([], [identity]),
                SSHConnectionPool.secretsFingerprint([], [selected])
            )
        }

        func testLiveSecretiveSignsInToTheLoopbackFixture() async throws {
            let environment = ProcessInfo.processInfo.environment
            guard let publicKey = environment["RAYON_SECRETIVE_LIVE_PUBLIC_KEY"] else {
                throw XCTSkip("Set RAYON_SECRETIVE_LIVE_PUBLIC_KEY and RAYON_SECRETIVE_LIVE_HOST_KEY to run the live Secretive test.")
            }
            let hostKey = try XCTUnwrap(
                environment["RAYON_SECRETIVE_LIVE_HOST_KEY"].flatMap(SSHHostKey.init(openSSH:)),
                "Specify the OpenSSH public host key of the loopback fixture."
            )
            let storage = try TestStorage()
            let identity = RDIdentity(username: "rayon", useSSHAgent: true)
            var draft = IdentityDraft(identity)
            draft.useSecretive = true
            draft.secretivePublicKey = publicKey
            let selected = draft.apply(to: identity)
            guard draft.isValid, !selected.publicKey.isEmpty else {
                return XCTFail("Specify one valid OpenSSH public key for the Secretive identity.")
            }
            let saved = try storage.storage.save(selected)
            let reloaded = try XCTUnwrap(storage.storage.record(RDIdentity.self, id: saved.id))
            let credentials = try reloaded.sshCredentials(environment: [:])
            let connection = try await SSHConnection.connect(.init(
                host: "127.0.0.1",
                port: 49327,
                username: reloaded.username,
                credentials: credentials,
                hostKeyStatus: { $0 == hostKey ? .trusted : .changed(saved: hostKey) }
            ))
            addTeardownBlock { await connection.close() }
            let result = try await connection.execute("whoami")
            XCTAssertEqual(result.status, 0)
            XCTAssertEqual(String(decoding: result.output, as: UTF8.self), reloaded.username + "\n")
        }

        /// A key is decrypted once per key and passphrase, not on every connect.
        func testAKeyIsDecryptedOnce() throws {
            let path = FileManager.default.temporaryDirectory.appendingPathComponent("rayon-key-\(UUID().uuidString)").path
            let keygen = Process()
            keygen.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
            keygen.arguments = ["-q", "-t", "ed25519", "-a", "64", "-N", "secret", "-f", path]
            try keygen.run()
            keygen.waitUntilExit()
            defer { try? FileManager.default.removeItem(atPath: path); try? FileManager.default.removeItem(atPath: path + ".pub") }
            var identity = RDIdentity(username: "deploy", password: "secret")
            identity.privateKey = try String(contentsOfFile: path, encoding: .utf8)

            let clock = ContinuousClock()
            let first = try clock.measure { _ = try identity.sshCredentials() }
            let again = try clock.measure { _ = try identity.sshCredentials() }
            XCTAssertLessThan(again * 10, first, "decrypted again")
            identity.password = "wrong"
            XCTAssertThrowsError(try identity.sshCredentials(), "a changed passphrase is tried")
        }
    }
#endif
