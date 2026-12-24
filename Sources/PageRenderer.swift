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
    static func Draw(_ Page: BookPage, Picture: UIImage?, ShowPlaceholder: Bool) {
        let PhotoRect = PageLayout.PhotoRect(Page)
        if let Picture {
            Picture.draw(in: PhotoRect)
        } else if ShowPlaceholder {
            UIColor(white: 0.93, alpha: 1).setFill()
            UIRectFill(PhotoRect)
        }
        if !Page.IsTitle, let Info = Page.Photo?.InfoText, !Info.isEmpty {
            let Font = PageLayout.BodyFont(PageLayout.InfoPointSize(Info))
            (Info as NSString).draw(
                with: PageLayout.InfoRect(Page),
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                attributes: PageLayout.Attributes(Font, PageLayout.InfoColor, Centered: true),
                context: nil)
        }
        if !Page.Content.isEmpty {
            let Font = PageLayout.TextFont(Page, PageLayout.FittedText(Page).PointSize)
            (Page.Content as NSString).draw(
                with: PageLayout.TextRect(Page),
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                attributes: PageLayout.Attributes(Font, PageLayout.TextColor, Centered: Page.IsTitle),
                context: nil)
        }
    }

    static func Thumbnail(_ Page: BookPage, BookId: UUID, Width: CGFloat) -> UIImage {
        let Scale = Width / PageLayout.Size.width
        let Format = UIGraphicsImageRendererFormat()
        Format.scale = 2
        Format.opaque = true
        let Bounds = CGRect(x: 0, y: 0, width: Width, height: PageLayout.Size.height * Scale)
        return UIGraphicsImageRenderer(bounds: Bounds, format: Format).image { Context in
            UIColor.white.setFill()
            Context.fill(Bounds)
            Context.cgContext.scaleBy(x: Scale, y: Scale)
            let Picture = Page.Photo.flatMap {
                LoadImage(BookStore.PhotoUrl(BookId, $0.FileName), MaxPixel: Width * 2)
            }
            Draw(Page, Picture: Picture, ShowPlaceholder: true)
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
        let Renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: PageLayout.Size), format: Format)
        var Failure: Error?
        try Renderer.writePDF(to: Target) { Context in
            for (Index, Page) in Item.Pages.enumerated() {
                autoreleasepool {
                    Context.beginPage()
                    var Picture: UIImage?
                    if let Photo = Page.Photo {
                        Picture = LoadForPdf(BookStore.PhotoUrl(Item.id, Photo.FileName), Quality)
                        if Picture == nil { Failure = MissingPhotoError(PageNumber: Index + 1) }
                    }
                    PageRenderer.Draw(Page, Picture: Picture, ShowPlaceholder: false)
                }
            }
        }
        if let Failure { throw Failure }
        return Target
    }

    private static func LoadForPdf(_ Url: URL, _ Quality: PdfQuality) -> UIImage? {
        switch Quality {
        case .Print:
            // Die JPEG-Datei wird unverändert in das PDF übernommen
            return UIImage(contentsOfFile: Url.path)
        case .Compact:
            guard let Small = PageRenderer.LoadImage(Url, MaxPixel: 1400),
                  let Raw = Small.jpegData(compressionQuality: 0.6) else { return nil }
            return UIImage(data: Raw)
        }
    }
}
