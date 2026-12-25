import UIKit
import ImageIO

/// Zeichnet Seiten für Miniaturen und PDF
enum PageRenderer {
    /// Bild verkleinert laden, ohne das Original vollständig in den Speicher zu holen
    static func LoadImage(_ Url: URL, MaxPixel: CGFloat) -> UIImage? {
        guard let Source = CGImageSourceCreateWithURL(Url as CFURL, nil) else { return nil }
        let Options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: MaxPixel
        ]
        guard let Result = CGImageSourceCreateThumbnailAtIndex(Source, 0, Options as CFDictionary) else { return nil }
        return UIImage(cgImage: Result)
    }

    /// Zeichnet eine Seite in den aktuellen Grafikkontext (Koordinaten in PDF-Punkten)
    static func Draw(_ Layout: PageLayout, Picture: UIImage?, ShowPlaceholder: Bool) {
        let Page = Layout.Page
        let ShowText = Layout.HasText && !Page.Content.isEmpty
        if let Picture, let Context = UIGraphicsGetCurrentContext() {
            Context.saveGState()
            Context.clip(to: Layout.PhotoRect)
            Picture.draw(in: Layout.ImageRect)
            if Layout.IsOverlay && (ShowText || !Layout.InfoText.isEmpty) { ShadePicture.draw(in: Layout.ShadeRect) }
            Context.restoreGState()
        } else if ShowPlaceholder {
            UIColor(white: 0.93, alpha: 1).setFill()
            UIRectFill(Layout.PhotoRect)
        }
        if !Layout.InfoText.isEmpty {
            DrawText(Layout.InfoText, Layout.InfoRect, PageLayout.BodyFont(Layout.InfoPointSize), Layout.InfoColor, Centered: true)
        }
        if ShowText {
            DrawText(Page.Content, Layout.TextRect, Layout.TextFont(Layout.FittedText.PointSize), Layout.TextColor, Centered: Page.IsTitle)
        }
    }

    private static func DrawText(_ Content: String, _ Area: CGRect, _ Font: UIFont, _ Color: UIColor, Centered: Bool) {
        (Content as NSString).draw(
            with: Area,
            options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
            attributes: PageLayout.Attributes(Font, Color, Centered: Centered),
            context: nil)
    }

    /// Verlauf als kleines Bild: Transparenz in gezeichneten Verläufen geht im PDF verloren (schwarzer Balken)
    private static let ShadePicture: UIImage = {
        let Format = UIGraphicsImageRendererFormat()
        Format.scale = 1
        Format.opaque = false
        Format.preferredRange = .standard
        let Steps = 256
        return UIGraphicsImageRenderer(size: CGSize(width: 4, height: Steps), format: Format).image { Context in
            for Step in 0..<Steps {
                UIColor.black.withAlphaComponent(PageLayout.ShadeStrength * CGFloat(Step) / CGFloat(Steps - 1)).setFill()
                Context.fill(CGRect(x: 0, y: Step, width: 4, height: 1))
            }
        }
    }()

    static func Thumbnail(_ Layout: PageLayout, BookId: UUID, Width: CGFloat) -> UIImage {
        let Scale = Width / Layout.Size.width
        let Format = UIGraphicsImageRendererFormat()
        Format.scale = 2
        Format.opaque = true
        let Bounds = CGRect(x: 0, y: 0, width: Width, height: Layout.Size.height * Scale)
        return UIGraphicsImageRenderer(bounds: Bounds, format: Format).image { Context in
            UIColor.white.setFill()
            Context.fill(Bounds)
            Context.cgContext.scaleBy(x: Scale, y: Scale)
            let Picture = Layout.Page.Photo.flatMap {
                LoadImage(BookStore.PhotoUrl(BookId, $0.FileName), MaxPixel: Width * 2.2)
            }
            Draw(Layout, Picture: Picture, ShowPlaceholder: true)
        }
    }
}

enum PdfQuality: String, CaseIterable, Identifiable {
    case Print, Compact

    var id: String { rawValue }
    var Title: String { self == .Print ? "Druckqualität" : "Kleine Datei" }
}

struct MissingPhotoError: LocalizedError {
    let PageNumber: Int
    var errorDescription: String? { "Das Foto auf Seite \(PageNumber) konnte nicht gelesen werden." }
}

enum PdfExporter {
    /// Erstellt das PDF im temporären Ordner und liefert seine Adresse
    static func Export(_ Item: Book, Quality: PdfQuality) throws -> URL {
        let Folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Export", isDirectory: true)
            .appendingPathComponent("\(Item.id.uuidString)-\(Quality.rawValue)", isDirectory: true)
        try? FileManager.default.removeItem(at: Folder)
        try FileManager.default.createDirectory(at: Folder, withIntermediateDirectories: true)
        let Target = Folder.appendingPathComponent(Item.PdfName).appendingPathExtension("pdf")

        let Format = UIGraphicsPDFRendererFormat()
        Format.documentInfo = [
            kCGPDFContextTitle as String: Item.Title,
            kCGPDFContextCreator as String: "Photobook"
        ]
        let Renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: PageLayout.Size(Item.Format)), format: Format)
        var Failure: Error?
        try Renderer.writePDF(to: Target) { Context in
            for (Index, Page) in Item.Pages.enumerated() {
                autoreleasepool {
                    Context.beginPage()
                    var Picture: UIImage?
                    if let Photo = Page.Photo {
                        Picture = LoadForPdf(BookStore.PhotoUrl(Item.id, Photo.FileName), Quality, Item.Format)
                        if Picture == nil { Failure = MissingPhotoError(PageNumber: Index + 1) }
                    }
                    PageRenderer.Draw(PageLayout(Page, Item.Format), Picture: Picture, ShowPlaceholder: false)
                }
            }
        }
        if let Failure { throw Failure }
        return Target
    }

    private static func LoadForPdf(_ Url: URL, _ Quality: PdfQuality, _ Format: PageFormat) -> UIImage? {
        switch Quality {
        case .Print:
            // Die JPEG-Datei wird unverändert in das PDF übernommen
            return UIImage(contentsOfFile: Url.path)
        case .Compact:
            guard let Small = PageRenderer.LoadImage(Url, MaxPixel: Format == .Portrait ? 1400 : 1900),
                  let Raw = Small.jpegData(compressionQuality: 0.6) else { return nil }
            return UIImage(data: Raw)
        }
    }
}
