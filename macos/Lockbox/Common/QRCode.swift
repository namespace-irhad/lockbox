import AppKit
import CoreImage

enum QRCode {
    private static let maximumBytes = 2000
    private static let pixelScale: CGFloat = 10

    static func image(for value: String) -> NSImage? {
        let data = Data(value.utf8)
        guard data.count <= maximumBytes else { return nil }
        let filter = CIFilter(name: "CIQRCodeGenerator")
        filter?.setValue(data, forKey: "inputMessage")
        filter?.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter?.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: pixelScale, y: pixelScale))
        let rep = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}
