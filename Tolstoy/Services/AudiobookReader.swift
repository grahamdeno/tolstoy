import AVFoundation
import CryptoKit
import Foundation
import UIKit

/// Reads an audiobook file on the phone: title, author, length, chapter marks and cover picture.
enum AudiobookReader {
    static let extensions: Set<String> = ["m4b", "m4a", "mp3", "aac"]

    struct Content {
        var title: String?
        var duration: Double
        var chapters: [AudioChapter]
        var cover: Data?
    }

    enum ReadError: LocalizedError {
        case unreadable, protected
        var errorDescription: String? {
            switch self {
            case .unreadable: return "This audio file couldn't be read."
            case .protected: return "This audiobook is copy-protected (bought from Audible or Apple Books, for example), so it can only play in the app it came from."
            }
        }
    }

    static func read(_ url: URL) async throws -> Content {
        let asset = AVURLAsset(url: url)
        guard try await asset.load(.isPlayable) else {
            throw try await asset.load(.hasProtectedContent) ? ReadError.protected : ReadError.unreadable
        }
        if try await asset.load(.hasProtectedContent) { throw ReadError.protected }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw ReadError.unreadable }

        let common = (try? await asset.load(.commonMetadata)) ?? []
        let title = await string(.commonIdentifierTitle, in: common)
        let artwork = AVMetadataItem.metadataItems(from: common, filteredByIdentifier: .commonIdentifierArtwork).first
        let coverData = try? await artwork?.load(.dataValue)

        var found: [AudioChapter] = []
        let groups = (try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: Locale.preferredLanguages)) ?? []
        for group in groups {
            let name = await string(.commonIdentifierTitle, in: group.items) ?? ""
            found.append(AudioChapter(title: name, start: group.timeRange.start.seconds))
        }
        return Content(title: title, duration: duration, chapters: AudioChapters.make(found, duration: duration),
                       cover: coverData.flatMap(scaledCover))
    }

    private static func string(_ identifier: AVMetadataIdentifier, in items: [AVMetadataItem]) async -> String? {
        guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first,
              let value = try? await item.load(.stringValue) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Covers are kept at up to 600 px on the long side, as JPEG.
    private static func scaledCover(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        guard longest > 600 else { return image.jpegData(compressionQuality: 0.85) }
        let scale = 600 / longest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.85)
    }
}

/// A file's fingerprint: SHA-256 of its contents, read in pieces so large audiobooks don't fill memory.
/// Worked out on the phone only.
enum FileFingerprint {
    static func of(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        var more = true
        while more {
            autoreleasepool {
                if let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                    hasher.update(data: chunk)
                } else {
                    more = false
                }
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
