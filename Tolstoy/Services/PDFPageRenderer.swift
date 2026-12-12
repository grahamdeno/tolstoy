import PDFKit
import UIKit

enum PDFPageRenderer {
    /// Claude reads images best at up to about 1568 px on the long edge; larger images are scaled down anyway.
    static let maxDimension: CGFloat = 1568

    static func image(for page: PDFPage, maxDimension: CGFloat = maxDimension) -> UIImage? {
        var bounds = page.bounds(for: .mediaBox)
        // A page turned 90 or 270 degrees draws wider than tall: swap so the render isn't shrunk.
        if page.rotation % 180 != 0 {
            bounds.size = CGSize(width: bounds.height, height: bounds.width)
        }
        let longEdge = max(bounds.width, bounds.height)
        guard longEdge > 0 else { return nil }
        let scale = maxDimension / longEdge
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        return page.thumbnail(of: size, for: .mediaBox)
    }

    static func jpegData(for page: PDFPage, maxDimension: CGFloat = maxDimension, quality: CGFloat = 0.8) -> Data? {
        image(for: page, maxDimension: maxDimension)?.jpegData(compressionQuality: quality)
    }

    /// Crops a picture out of a rendered page. `normalized` is the box Claude gave, as fractions of the page image.
    static func cropFigure(from page: UIImage, normalized: CGRect, quality: CGFloat = 0.85) -> Data? {
        guard let cg = page.cgImage else { return nil }
        let size = CGSize(width: cg.width, height: cg.height)
        guard let rect = FigureMarkup.cropRect(normalized: normalized, imageSize: size),
              let cropped = cg.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped).jpegData(compressionQuality: quality)
    }
}
