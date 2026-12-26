// From the project root:
// swiftc -parse-as-library -import-objc-header BOOM/Archive.h -larchive BOOM/Library/*.swift BOOM/Preferences.swift Tests/PDFRendering.swift -o /tmp/boom-pdf-test && /tmp/boom-pdf-test
import PDFKit

@main
struct PDFRenderingTests {
    static func main() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let data = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 424, height: 612)
        let crop = CGRect(x: 30, y: 48, width: 320, height: 480)
        let canvas = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &media, nil)!
        let angles = [0, 90, 180, 270]
        for _ in angles {
            canvas.beginPDFPage(nil)
            canvas.setFillColor(gray: 0, alpha: 1)
            canvas.fill(crop)
            canvas.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            canvas.fill(CGRect(x: crop.minX, y: crop.maxY - 80, width: 80, height: 80))
            canvas.endPDFPage()
        }
        canvas.closePDF()
        let document = PDFDocument(data: data as Data)!
        for (index, rotation) in angles.enumerated() {
            let page = document.page(at: index)!
            page.setBounds(crop, for: .cropBox)
            page.rotation = rotation
        }
        precondition(document.write(to: url))
        let source = try ComicSource(url)
        var orientations = ComicSource.OrientationIndex()
        try source.scanOrientations(through: 3, into: &orientations)
        precondition(orientations.wide == IndexSet([1, 3]))
        for (index, rotation) in angles.enumerated() {
            // Check both downsampled previews and enlarged reading bitmaps.
            for pixels in [200, 480, 3000] {
                let image = try source.render(index, pixels: pixels)
                let w = image.width, h = image.height
                precondition(max(w, h) == pixels && (w > h) == (rotation % 180 != 0))
                let bytes = image.dataProvider!.data!
                let buffer = CFDataGetBytePtr(bytes)!
                let corners = [(3, 3), (w - 4, 3), (w - 4, h - 4), (3, h - 4)]
                for (corner, point) in corners.enumerated() {
                    let offset = point.1 * image.bytesPerRow + point.0 * 4
                    let red = buffer[offset] > 200
                    precondition(buffer[offset + 1] < 40 && buffer[offset + 2] < 40 && red == (corner == index),
                                 "Unexpected padding or orientation at \(rotation)°, \(pixels) px, corner \(corner)")
                }
            }
        }
        print("PDF crop, rotation and scaling passed for all 12 cases.")
    }
}
