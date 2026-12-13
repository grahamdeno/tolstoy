import PDFKit
import SwiftUI
import UIKit

/// First page of the PDF when it can be drawn, otherwise a cloth binding with the title's letter.
struct BookCover: View {
    let title: String
    let pdfURL: URL
    var width: CGFloat = 72

    @State private var thumbnail: UIImage?

    var body: some View {
        ZStack {
            ClothCover(title: title, width: width)
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: width, height: (width * 1.444).rounded())
        .clipShape(RoundedRectangle(cornerRadius: Radius.cover(width: width), style: .continuous))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color(red: 0.12, green: 0.08, blue: 0.05).opacity(0.35))
                .frame(width: max(3, width * 0.06))
        }
        .shadow(color: Color(red: 0.12, green: 0.08, blue: 0.05).opacity(0.18), radius: 4, y: 2)
        .accessibilityHidden(true)
        .task(id: pdfURL.path) {
            thumbnail = ThumbnailCache.image(for: pdfURL)
        }
    }
}

private struct ClothCover: View {
    let title: String
    let width: CGFloat

    var body: some View {
        let cloth = CoverCloth.cloth(for: title)
        ZStack {
            cloth.cloth.color
            VStack(spacing: 0) {
                foilLine(cloth.foil.color)
                    .padding(.top, 12)
                Spacer()
                Text(CoverCloth.monogram(for: title))
                    .font(.system(size: max(14, width * 0.36), weight: .semibold, design: .serif))
                    .foregroundStyle(cloth.foil.color)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Spacer()
                foilLine(cloth.foil.color)
                    .padding(.bottom, 12)
            }
        }
    }

    private func foilLine(_ color: Color) -> some View {
        Rectangle()
            .fill(color)
            .frame(height: 1.5)
            .padding(.horizontal, 8)
    }
}

@MainActor
enum ThumbnailCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 40
        return cache
    }()

    static func image(for url: URL) -> UIImage? {
        let key = url.path as NSString
        if let hit = cache.object(forKey: key) { return hit }
        if !FileManager.default.fileExists(atPath: url.path) {
            // EPUBs keep their cover picture beside where the PDF would be.
            let cover = url.deletingLastPathComponent().appendingPathComponent("cover.jpg")
            guard let image = UIImage(contentsOfFile: cover.path) else { return nil }
            cache.setObject(image, forKey: key)
            return image
        }
        guard FileManager.default.fileExists(atPath: url.path),
              let document = PDFDocument(url: url),
              let page = document.page(at: 0) else { return nil }
        let image = page.thumbnail(of: CGSize(width: 216, height: 312), for: .mediaBox)
        cache.setObject(image, forKey: key)
        return image
    }
}
