//
//  IdentityNicknameTests.swift
//  RayonModuleTests
//

@testable import RayonModule
import XCTest

#if os(macOS)
    final class IdentityNicknameTests: XCTestCase {
        func testNicknameLabelsAndFindsAnIdentityWithoutChangingItsSSHUsername() {
            let identity = RDIdentity(username: "deploy", password: "example", comment: "Temporary", group: "Servers")
            XCTAssertEqual(identity.displayName, "deploy")
            let draft = IdentityDraft(identity)
            XCTAssertTrue(draft.nickname.isEmpty)

            var edited = draft
            edited.nickname = "  Backup Key \n"
            XCTAssertTrue(edited.differs(from: identity))
            let named = edited.apply(to: identity)
            XCTAssertEqual(named.nickname, "Backup Key")
            XCTAssertEqual(named.displayName, "Backup Key")
            XCTAssertEqual(IdentityDraft(named).nickname, "Backup Key")
            for term in ["backup KEY", "deploy", "servers", "Temporary", "", "  \n "] {
                XCTAssertTrue(named.isQualifiedForSearch(text: term))
            }
            XCTAssertFalse(named.isQualifiedForSearch(text: "unrelated"))
            XCTAssertTrue(named.shortDescription().contains("Backup Key"))
            XCTAssertTrue(named.shortDescription().contains("deploy"))
            XCTAssertTrue(named.shortDescription().contains("Servers"))
            XCTAssertTrue(named.shortDescription().contains("Temporary"))
            XCTAssertEqual(named.loginUsername(override: nil), "deploy")
            XCTAssertEqual(named.loginUsername(override: "admin"), "admin")
            XCTAssertEqual(
                SSHConnectionPool.secretsFingerprint([], [named]),
                SSHConnectionPool.secretsFingerprint([], [identity])
            )

            edited.nickname = " \n "
            let cleared = edited.apply(to: named)
            XCTAssertNil(cleared.nickname)
            XCTAssertEqual(cleared, identity)
            XCTAssertEqual(cleared.shortDescription(), identity.shortDescription())
        }

        func testSecretiveIdentitiesWithTheSameUsernameKeepTheirOwnNicknamesAndKeys() {
            func makeIdentity(nickname: String) -> RDIdentity {
                let identity = RDIdentity(username: "deploy", useSSHAgent: true)
                var draft = IdentityDraft(identity)
                draft.useSecretive = true
                draft.nickname = nickname
                draft.secretivePublicKey = RDIdentity.generateEd25519KeyPair().publicKey
                XCTAssertTrue(draft.isValid)
                return draft.apply(to: identity)
            }

            let backup = makeIdentity(nickname: "Backup Key")
            let production = makeIdentity(nickname: "Production Key")
            let identities = [backup, production]
            XCTAssertEqual(identities.map(\.username), ["deploy", "deploy"])
            XCTAssertEqual(identities.map(\.displayName), ["Backup Key", "Production Key"])
            XCTAssertEqual(identities.filter { $0.isQualifiedForSearch(text: "backup") }.map(\.id), [backup.id])
            XCTAssertEqual(identities.filter { $0.isQualifiedForSearch(text: "production") }.map(\.id), [production.id])
            XCTAssertTrue(identities.allSatisfy { $0.useSecretive == true && !$0.publicKey.isEmpty })
            XCTAssertNotEqual(backup.publicKey, production.publicKey)

            var edit = IdentityDraft(backup)
            edit.nickname = "Archive Key"
            let renamed = edit.apply(to: backup)
            XCTAssertEqual(renamed.displayName, "Archive Key")
            XCTAssertEqual(renamed.id, backup.id)
            XCTAssertEqual(renamed.publicKey, backup.publicKey)
            XCTAssertEqual(renamed.useSecretive, true)
            XCTAssertEqual(renamed.loginUsername(override: nil), production.loginUsername(override: nil))
        }

        func testSignInDescriptionUsesOneLineWithoutTerminalControlCharacters() {
            var identity = RDIdentity(username: "deploy", password: "example", comment: "Temporary", group: "Servers")
            let original = identity.signInDescription
            identity.nickname = " \u{001B}[31mBackup\nKey\u{009B} "
            let description = identity.signInDescription
            XCTAssertTrue(description.contains("Backup Key"))
            XCTAssertTrue(description.contains(identity.getKeyType()))
            XCTAssertTrue(description.contains("Servers"))
            XCTAssertTrue(description.contains("Temporary"))
            XCTAssertNil(description.rangeOfCharacter(from: .controlCharacters.union(.newlines)))
            identity.nickname = " \u{001B}\n "
            XCTAssertEqual(identity.signInDescription, original)
        }
    }
#elseif os(iOS)
    final class SyncedMacIdentityTests: XCTestCase {
        func testEditingAnAgentOnIOSPreservesItsMacSettingsWithoutOfferingItsKey() {
            var original = RDIdentity(username: "deploy", nickname: "Mac key", publicKey: "saved selection", useSSHAgent: true)
            original.useSecretive = true
            var draft = IdentityDraft(original)
            XCTAssertTrue(draft.isValid)
            XCTAssertFalse(draft.differs(from: original))
            XCTAssertTrue(draft.publicKey.isEmpty)
            draft.comment = "Updated on iPhone"
            let edited = draft.apply(to: original)
            XCTAssertEqual(edited.useSecretive, true)
            XCTAssertEqual(edited.publicKey, original.publicKey)
            XCTAssertEqual(edited.nickname, original.nickname)
            XCTAssertEqual(edited.displayName, edited.username)
            XCTAssertEqual(edited.authDescription, RDIdentity(useSSHAgent: true).authDescription)
            XCTAssertFalse(edited.signInDescription.contains("Mac key"))
            XCTAssertThrowsError(try edited.sshCredentials(environment: ["SSH_AUTH_SOCK": "/tmp/unused"]))

            draft.method = .password
            draft.password = "example"
            let changed = draft.apply(to: edited)
            XCTAssertFalse(changed.useSSHAgent)
            XCTAssertNil(changed.useSecretive)
            XCTAssertTrue(changed.publicKey.isEmpty)
            XCTAssertEqual(changed.nickname, original.nickname)
            XCTAssertNoThrow(try changed.sshCredentials())
        }
    }
#endif

final class AutomaticIdentityTests: XCTestCase {
    func testAutomaticLoginOnlyOffersTheMacSelectionOnMac() {
        var agent = RDIdentity(username: "agent", useSSHAgent: true)
        agent.useSecretive = true
        let local = RDIdentity(username: "user", password: "example")
        let candidates = RayonStore.autoAuth([agent, local])
        #if os(macOS)
            XCTAssertEqual(candidates.map(\.id), [agent.id, local.id])
        #else
            XCTAssertEqual(candidates.map(\.id), [local.id])
        #endif
    }
}
