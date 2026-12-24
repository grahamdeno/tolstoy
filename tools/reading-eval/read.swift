import CoreGraphics
import Foundation
import ImageIO

// Reads the test pages the way the app's background queue does: in order, up to 2000 pixels on the long edge, with the
// last three pages' edges used to spot running heads. Also writes the smaller JPEG the app sends to Claude.
let dir = URL(fileURLWithPath: CommandLine.arguments[1])

func scaled(_ image: CGImage, longEdge: CGFloat) -> CGImage {
    let k = longEdge / CGFloat(max(image.width, image.height))
    let w = Int((CGFloat(image.width) * k).rounded()), h = Int((CGFloat(image.height) * k).rounded())
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.interpolationQuality = .high
    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return c.makeImage()!
}

struct Entry: Decodable { let id: String; let book: String }
let pages = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: dir.appendingPathComponent("pages.json")))
var recent: [Set<String>] = [], book = "", confidence: [String: Double] = [:]
for p in pages {
    if p.book != book { book = p.book; recent = [] }
    let url = dir.appendingPathComponent(p.id + ".jpg")
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let scan = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("can't open \(p.id)") }
    let edges = recent.suffix(3).reduce(into: Set<String>()) { $0.formUnion($1) }
    guard let lines = OnDeviceReader.lines(in: scaled(scan, longEdge: 2000)) else { fatalError("can't read \(p.id)") }
    let page = OnDeviceReader.page(from: lines, recentEdges: edges)
    recent.append(Set(page.edges))
    confidence[p.id] = page.confidence
    try page.text.write(to: dir.appendingPathComponent(p.id + ".iphone.txt"), atomically: true, encoding: .utf8)
    let out = CGImageDestinationCreateWithURL(dir.appendingPathComponent(p.id + ".claude.jpg") as CFURL, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(out, scaled(scan, longEdge: 1568), [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    CGImageDestinationFinalize(out)
}
try JSONEncoder().encode(confidence).write(to: dir.appendingPathComponent("confidence.json"))
print("Read \(pages.count) pages. Flagged as hard to read: \(confidence.values.filter { $0 < OnDeviceReader.unsureBelow }.count)")
