import Foundation
import Testing
@testable import Marune

@MainActor
struct CalendarImportPrivacyAuditTests {
    @Test("Production logging avoids ad-hoc console and fatal-detail APIs")
    func forbiddenLoggingAPIsAreAbsent() throws {
        let root = repositoryRoot().appendingPathComponent("Marune", isDirectory: true)
        let files = try swiftFiles(below: root)
        let forbidden = try NSRegularExpression(
            pattern: #"(?<![A-Za-z0-9_])(print|debugPrint|NSLog|os_log|fatalError)\s*\("#
        )
        let directLogger = try NSRegularExpression(
            pattern: #"(?<![A-Za-z0-9_])Logger\s*\("#
        )

        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(source.startIndex..<source.endIndex, in: source)
            #expect(forbidden.firstMatch(in: source, range: range) == nil,
                    "Forbidden console/fatal API in \(file.path)")
            if file.lastPathComponent != "AppLogger.swift" {
                #expect(directLogger.firstMatch(in: source, range: range) == nil,
                        "Logger construction must remain centralized: \(file.path)")
            }
        }
    }

    @Test("Calendar import log statements contain counts and stable types, not content")
    func calendarImportLogsExcludeSensitiveContent() throws {
        let root = repositoryRoot()
            .appendingPathComponent("Marune/AppCore/CalendarImport", isDirectory: true)
        let forbiddenPayloadTerms = [
            ".title", ".notes", ".urlString", ".location", "attendee", "organizer",
            "sourceSelectionSnapshotData", ".contentHash",
            ".calendarItemIdentifier", ".externalIdentifier",
        ]

        for file in try swiftFiles(below: root) {
            let lines = try String(contentsOf: file, encoding: .utf8)
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map(String.init)
            for index in lines.indices where lines[index].contains("AppLogger.calendarImport") {
                let end = min(lines.count, index + 4)
                let statement = lines[index..<end].joined(separator: "\n")
                for term in forbiddenPayloadTerms {
                    #expect(!statement.localizedCaseInsensitiveContains(term),
                            "Sensitive token \(term) in \(file.path)")
                }
            }
        }
    }

    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func swiftFiles(below root: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            Issue.record("Could not enumerate \(root.path)")
            return []
        }
        return enumerator.compactMap { value in
            guard let url = value as? URL,
                  url.pathExtension == "swift" else { return nil }
            return url
        }.sorted { $0.path < $1.path }
    }
}
