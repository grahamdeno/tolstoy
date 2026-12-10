import PDFKit
import UIKit

enum PDFPageRenderer {
    /// Claude reads images best at up to about 1568 px on the long edge; larger images are scaled down anyway.
    static let maxDimension: CGFloat = 1568

    static func jpegData(for page: PDFPage, maxDimension: CGFloat = maxDimension, quality: CGFloat = 0.8) -> Data? {
        let bounds = page.bounds(for: .mediaBox)
        let longEdge = max(bounds.width, bounds.height)
        guard longEdge > 0 else { return nil }
        let scale = maxDimension / longEdge
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        let image = page.thumbnail(of: size, for: .mediaBox)
        return image.jpegData(compressionQuality: quality)
    }
}
