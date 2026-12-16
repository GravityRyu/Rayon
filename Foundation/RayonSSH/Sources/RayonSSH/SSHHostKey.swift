//
//  SSHHostKey.swift
//  RayonSSH
//

import Crypto
import Foundation
import NIOCore
import NIOSSH

/// A server's public host key as SSH sends it on the wire.
public struct SSHHostKey: Sendable, Hashable, Codable {
    /// The algorithm as SSH names it, "ssh-ed25519" for one.
    public let type: String
    /// The whole key blob, type string included, as in `known_hosts`.
    public let key: Data

    public init(type: String, key: Data) {
        self.type = type
        self.key = key
    }

    #if os(macOS)
        /// Parses the algorithm and key in an OpenSSH public key line.
        public init?(openSSH: String) {
            let line = openSSH.trimmingCharacters(in: .whitespacesAndNewlines)
            let fields = line.split(maxSplits: 2, whereSeparator: \.isWhitespace)
            guard !line.contains(where: \.isNewline), fields.count >= 2,
                  let data = Data(base64Encoded: String(fields[1])),
                  let key = try? NIOSSHPublicKey(openSSHPublicKey: "\(fields[0]) \(fields[1])")
            else { return nil }
            self.init(key)
            guard self.key == data else { return nil }
        }
    #endif

    init(_ publicKey: NIOSSHPublicKey) {
        var buffer = ByteBuffer()
        publicKey.write(to: &buffer)
        let blob = Data(buffer.readableBytesView)
        var reader = buffer
        let type = reader.readLengthPrefixedSlice(as: UInt32.self).map { String(buffer: $0) } ?? "unknown"
        self.init(type: type, key: blob)
    }

    /// What `ssh-keygen -l` prints for the key.
    public var fingerprint: String {
        let digest = Data(SHA256.hash(data: key)).base64EncodedString()
        return "SHA256:" + digest.replacingOccurrences(of: "=", with: "")
    }
}

/// How a host key compares with the one saved for its address.
public enum SSHHostKeyStatus: Sendable, Equatable {
    case trusted
    /// Nothing is saved for the address yet.
    case unknown
    /// A different key is saved for the address.
    case changed(saved: SSHHostKey)
}
