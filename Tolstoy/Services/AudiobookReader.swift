import AVFoundation
import CryptoKit
import Foundation
import UIKit

/// Reads an audiobook file on the phone: title, author, length, chapter marks and cover picture.
enum AudiobookReader {
    /// From 0.57.2 also .mp4: some audiobook backups use it (an "MPEG-4 movie" holding only sound and a cover).
    static let extensions: Set<String> = ["m4b", "m4a", "mp3", "aac", "mp4"]

    static func isAudio(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    struct Content {
        var title: String?
        var duration: Double
        var chapters: [AudioChapter]
        var cover: Data?
        /// The album tag: for a book in several files, usually the book's title.
        var album: String?
        /// The track number, for putting several files in order.
        var track: Int?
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

    /// `precise` measures length exactly (slower), for files that will be joined so chapter times match playback.
    static func read(_ url: URL, precise: Bool = false) async throws -> Content {
        let asset = AVURLAsset(url: url, options: precise ? [AVURLAssetPreferPreciseDurationAndTimingKey: true] : nil)
        guard try await asset.load(.isPlayable) else {
            throw try await asset.load(.hasProtectedContent) ? ReadError.protected : ReadError.unreadable
        }
        if try await asset.load(.hasProtectedContent) { throw ReadError.protected }
        // An audiobook needs sound; an .mp4 with no audio track is a video, not a book.
        guard !(try await asset.loadTracks(withMediaType: .audio)).isEmpty else { throw ReadError.unreadable }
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
        let album = await string(.commonIdentifierAlbumName, in: common)
        let all = (try? await asset.load(.metadata)) ?? []
        return Content(title: title, duration: duration, chapters: AudioChapters.make(found, duration: duration),
                       cover: coverData.flatMap(scaledCover), album: album, track: await trackNumber(in: all))
    }

    /// The track number from an MP3's ID3 tag ("3" or "3/12") or an M4A's iTunes tag.
    private static func trackNumber(in items: [AVMetadataItem]) async -> Int? {
        for identifier in [AVMetadataIdentifier.id3MetadataTrackNumber, .iTunesMetadataTrackNumber] {
            guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first else { continue }
            if let text = try? await item.load(.stringValue), let number = Int(text.split(separator: "/").first ?? "") {
                return number
            }
            if let number = try? await item.load(.numberValue) { return number.intValue }
            if let data = try? await item.load(.dataValue), data.count >= 4 {
                return Int(data[data.startIndex + 2]) << 8 | Int(data[data.startIndex + 3])
            }
        }
        return nil
    }

    /// The narrator's player item: the file itself, or several files joined end to end as one book.
    static func playerItem(folder: URL, info: AudioInfo) async -> AVPlayerItem? {
        guard let parts = info.parts, parts.count > 1 else {
            return AVPlayerItem(url: folder.appendingPathComponent(info.fileName))
        }
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            return nil
        }
        var cursor = CMTime.zero
        for part in parts {
            // Precise timing, as at import, so each file starts where its chapter says. A missing or unreadable part
            // stops here rather than shifting every later chapter.
            let asset = AVURLAsset(url: folder.appendingPathComponent(part.fileName),
                                   options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let source = try? await asset.loadTracks(withMediaType: .audio).first,
                  let range = try? await source.load(.timeRange),
                  (try? track.insertTimeRange(range, of: source, at: cursor)) != nil else { return nil }
            cursor = CMTimeAdd(cursor, range.duration)
        }
        return AVPlayerItem(asset: composition)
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
