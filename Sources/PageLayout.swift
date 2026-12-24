import UIKit

/// Maße einer Seite in PDF-Punkten (DIN A4 hoch). Editor, Miniaturen und PDF verwenden dieselben Werte.
enum PageLayout {
    static let Size = CGSize(width: 595.28, height: 841.89)
    /// 1 cm
    static let Margin: CGFloat = 72 / 2.54
    static let ContentWidth = Size.width - 2 * Margin
    /// Höchstens quadratischer Fotobereich, damit unter Hochformatfotos Platz für den Text bleibt
    static let MaxPhotoHeight = ContentWidth

    static let InfoGap: CGFloat = 7
    static let InfoHeight: CGFloat = 13
    static let TextGap: CGFloat = 16
    static let TitleGap: CGFloat = 26

    static let InfoColor = UIColor(white: 0.5, alpha: 1)
    static let TextColor = UIColor(white: 0.1, alpha: 1)

    static func PhotoRect(_ Page: BookPage) -> CGRect {
        // Ohne Foto wird Platz für ein Querformatfoto (4:3) freigehalten
        let Aspect: CGFloat
        if let Photo = Page.Photo, Photo.PixelWidth > 0, Photo.PixelHeight > 0 {
            Aspect = CGFloat(Photo.PixelWidth) / CGFloat(Photo.PixelHeight)
        } else {
            Aspect = 4 / 3
        }
        var Width = ContentWidth
        var Height = Width / Aspect
        if Height > MaxPhotoHeight {
            Height = MaxPhotoHeight
            Width = Height * Aspect
        }
        let Top = Page.IsTitle ? (Size.height - Height) / 2 : Margin
        return CGRect(x: (Size.width - Width) / 2, y: Top, width: Width, height: Height)
    }

    static func InfoRect(_ Page: BookPage) -> CGRect {
        CGRect(x: Margin, y: PhotoRect(Page).maxY + InfoGap, width: ContentWidth, height: InfoHeight)
    }

    static func TextRect(_ Page: BookPage) -> CGRect {
        let Top = Page.IsTitle ? PhotoRect(Page).maxY + TitleGap : InfoRect(Page).maxY + TextGap
        return CGRect(x: Margin, y: Top, width: ContentWidth, height: Size.height - Margin - Top)
    }

    // MARK: Schrift

    // Helvetica Neue läuft in jeder Größe gleich, daher stimmen die Zeilenumbrüche in Editor und PDF überein
    static func BodyFont(_ PointSize: CGFloat) -> UIFont {
        UIFont(name: "HelveticaNeue", size: PointSize) ?? .systemFont(ofSize: PointSize)
    }

    static func TitleFont(_ PointSize: CGFloat) -> UIFont {
        UIFont(name: "HelveticaNeue-Medium", size: PointSize) ?? .systemFont(ofSize: PointSize, weight: .medium)
    }

    static func TextFont(_ Page: BookPage, _ PointSize: CGFloat) -> UIFont {
        Page.IsTitle ? TitleFont(PointSize) : BodyFont(PointSize)
    }

    static func Attributes(_ Font: UIFont, _ Color: UIColor, Centered: Bool) -> [NSAttributedString.Key: Any] {
        let Style = NSMutableParagraphStyle()
        Style.alignment = Centered ? .center : .left
        return [.font: Font, .foregroundColor: Color, .paragraphStyle: Style]
    }

    /// Größte Schrift, mit der der Text in seinen Bereich passt. Fits ist false, wenn er selbst in der kleinsten zu lang ist.
    static func FittedText(_ Page: BookPage) -> (PointSize: CGFloat, Fits: Bool) {
        let Largest: CGFloat = Page.IsTitle ? 36 : 12
        let Smallest: CGFloat = Page.IsTitle ? 14 : 8
        let Area = TextRect(Page).size
        var PointSize = Largest
        while true {
            let Needed = (Page.Content as NSString).boundingRect(
                with: CGSize(width: Area.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: Attributes(TextFont(Page, PointSize), TextColor, Centered: Page.IsTitle),
                context: nil)
            if Needed.height <= Area.height { return (PointSize, true) }
            if PointSize <= Smallest { return (Smallest, false) }
            PointSize = max(Smallest, PointSize - (Page.IsTitle ? 2 : 0.5))
        }
    }

    /// Die Infozeile bleibt einzeilig; lange Ortsnamen werden etwas kleiner gesetzt
    static func InfoPointSize(_ InfoText: String) -> CGFloat {
        let Regular: CGFloat = 8.5
        let Width = (InfoText as NSString).size(withAttributes: [.font: BodyFont(Regular)]).width
        return Width <= ContentWidth ? Regular : max(5, Regular * ContentWidth / Width * 0.99)
    }
}
