//
//  IdentityDraft.swift
//  RayonModule
//
//  Shared identity validation and draft state across macOS and iOS.
//

import Foundation
import RayonSSH

public extension RDIdentity {
    /// An OpenSSH public key starts with its algorithm — and ecdsa-sha2-* and the
    /// FIDO sk-* types contain no "ssh-" for a substring check to find.
    static func looksLikePublicKey(_ string: String) -> Bool {
        let prefixes = ["ssh-rsa", "ssh-ed25519", "ecdsa-sha2-", "sk-ssh-", "sk-ecdsa-"]
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return prefixes.contains { trimmed.hasPrefix($0) }
    }

    static func looksLikePrivateKey(_ string: String) -> Bool {
        string.contains("PRIVATE KEY")
    }

    internal static func parseSecretivePublicKey(_ text: String) -> SSHHostKey? {
        guard let key = SSHHostKey(openSSH: text), !key.type.hasSuffix("-cert-v01@openssh.com") else { return nil }
        return key
    }

    /// Generates a new OpenSSH Ed25519 key pair in memory via Citadel and NIOSSH.
    static func generateEd25519KeyPair(comment: String = "Rayon") -> (privateKey: String, publicKey: String) {
        SSHPrivateKey.generateEd25519KeyPair(comment: comment)
    }
}

/// Editable copy of an identity.
public struct IdentityDraft: Equatable, Sendable {
    public enum Method: Hashable, Sendable {
        case keyPair
        case password
        case sshAgent
    }

    public var username = ""
    public var nickname = ""
    public var group = ""
    public var method: Method = .password
    public var useSecretive = false
    public var secretivePublicKey = ""
    public var password = ""
    public var passphrase = ""
    public var privateKey = ""
    public var publicKey = ""
    public var comment = ""
    public var automatic = true

    public init() {}

    public init(_ identity: RDIdentity) {
        username = identity.username
        nickname = identity.nickname ?? ""
        group = identity.group
        useSecretive = identity.useSecretive == true
        if identity.useSSHAgent {
            method = .sshAgent
            if useSecretive {
                secretivePublicKey = identity.publicKey
            }
            password = ""
            passphrase = ""
        } else if identity.privateKey.isEmpty {
            method = .password
            password = identity.password
            passphrase = ""
        } else {
            method = .keyPair
            password = ""
            passphrase = identity.password
        }
        privateKey = identity.privateKey
        if !identity.useSSHAgent {
            publicKey = identity.publicKey
        }
        comment = identity.comment
        automatic = identity.authenticAutomatically
    }

    public var isValid: Bool {
        guard !username.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        switch method {
        case .password:
            return !password.isEmpty
        case .keyPair:
            return !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .sshAgent:
            return !useSecretive || isSecretivePublicKeyValid
        }
    }

    public var isSecretivePublicKeyValid: Bool {
        let text = secretivePublicKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || RDIdentity.parseSecretivePublicKey(text) != nil
    }

    public func apply(to identity: RDIdentity) -> RDIdentity {
        var result = identity
        result.username = username.trimmingCharacters(in: .whitespaces)
        let trimmedNickname = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        result.nickname = trimmedNickname.isEmpty ? nil : trimmedNickname
        result.group = group
        result.useSSHAgent = (method == .sshAgent)
        result.useSecretive = result.useSSHAgent && useSecretive ? true : nil
        switch method {
        case .keyPair:
            result.password = passphrase
            result.privateKey = privateKey
            result.publicKey = publicKey
        case .password:
            result.password = password
            result.privateKey = ""
            result.publicKey = ""
        case .sshAgent:
            result.password = ""
            result.privateKey = ""
            if useSecretive, let key = RDIdentity.parseSecretivePublicKey(secretivePublicKey) {
                result.publicKey = "\(key.type) \(key.key.base64EncodedString())"
            } else {
                result.publicKey = ""
            }
        }
        result.comment = comment
        result.authenticAutomatically = automatic
        return result
    }

    public func differs(from identity: RDIdentity) -> Bool {
        let originalMethod: Method = identity.useSSHAgent ? .sshAgent : (identity.privateKey.isEmpty ? .password : .keyPair)
        return method != originalMethod || apply(to: identity) != identity
    }
}
