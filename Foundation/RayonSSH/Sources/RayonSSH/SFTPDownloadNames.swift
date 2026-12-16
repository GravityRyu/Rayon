//
//  SFTPDownloadNames.swift
//  RayonSSH
//

import Darwin
import Foundation

/// Reserves distinct destinations in a local download directory before jobs start.
public struct SFTPDownloadNames {
    private let directory: URL
    private let caseSensitive: Bool
    private var reserved: Set<String> = []

    public init(in directory: URL) {
        self.directory = directory
        caseSensitive = (try? directory.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?
            .volumeSupportsCaseSensitiveNames == true
    }

    /// Reserves a single filename, adding a numeric suffix before its extension when taken.
    public mutating func reserve(_ name: String) -> URL {
        let base = directory.appendingPathComponent(name)
        let ext = base.pathExtension
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        let stem = base.deletingPathExtension().lastPathComponent
        var candidate = base
        var duplicate = 1
        while true {
            let component = candidate.lastPathComponent
            let key = caseSensitive ? component : component.folding(options: .caseInsensitive, locale: nil)
            var info = stat()
            if !reserved.contains(key), lstat(candidate.path, &info) != 0 {
                reserved.insert(key)
                return candidate
            }
            duplicate += 1
            candidate = directory.appendingPathComponent("\(stem).\(duplicate)\(suffix)")
        }
    }
}
