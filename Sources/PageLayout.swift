import UIKit

/// Maße einer Seite in PDF-Punkten (DIN A4). Editor, Miniaturen und PDF verwenden dieselben Werte.
///
/// Hochformat: Foto mit Rand, darunter Infozeile und Kommentar.
/// Hochformat randlos: Foto oben über die ganze Seitenbreite, Infozeile auf dem Foto, darunter der Kommentar.
/// Querformat: Foto so groß wie möglich, Infozeile (Titelseite: Titel) am unteren Rand auf dem Foto, kein Kommentar.
struct PageLayout {
    let Page: BookPage
    let Format: PageFormat

    init(_ Page: BookPage, _ Format: PageFormat) {
        self.Page = Page
        self.Format = Format
    }

    static func Size(_ Format: PageFormat) -> CGSize {
        Format.IsLandscape ? CGSize(width: 841.89, height: 595.28) : CGSize(width: 595.28, height: 841.89)
    }

    /// 1 cm
    static let Margin: CGFloat = 72 / 2.54
    private static let InfoHeight: CGFloat = 13
    /// Im Querformat darf seitlich höchstens so viel abgeschnitten werden (3:2-Fotos verlieren rund 6 %)
    private static let MaxCrop: CGFloat = 1.1

    /// Hochformat randlos: Höhe eines hochkant aufgenommenen 4:3-Fotos bei voller Breite; darunter bleiben 1,7 cm für Text.
    /// 2:3-Fotos werden dafür oben und unten leicht beschnitten (rund 11 %).
    private static let MaxFullAspect: CGFloat = 3 / 4
    private static let MaxFullCrop: CGFloat = 1.13

    var Size: CGSize { Self.Size(Format) }
    private var ContentWidth: CGFloat { Size.width - 2 * Self.Margin }
    private var IsLandscape: Bool { Format.IsLandscape }
    private var IsFull: Bool { Format == .PortraitFull }
    /// Platz unter dem Foto
    private var Rest: CGFloat { Size.height - PhotoRect.maxY }

    // Schrift auf dem Foto: weiß mit dunklem Verlauf dahinter
    var IsInfoOnPhoto: Bool { Format != .Portrait && Page.Photo != nil }
    var IsTextOnPhoto: Bool { TextGrowsUp && Page.Photo != nil }
    /// Der Titel steht am unteren Rand des Fotos: im Querformat immer, randlos nur, wenn darunter kein Platz ist
    var TextGrowsUp: Bool { IsLandscape || (IsFull && Page.IsTitle && Rest < 120) }
    /// Im Querformat gibt es nur auf der Titelseite Text
    var HasText: Bool { Page.IsTitle || !IsLandscape }
    /// Infozeile, leer auf der Titelseite
    var InfoText: String { Page.IsTitle ? "" : Page.Photo?.InfoText ?? "" }

    var InfoColor: UIColor { IsInfoOnPhoto ? .white : UIColor(white: 0.5, alpha: 1) }
    var TextColor: UIColor { IsTextOnPhoto ? .white : UIColor(white: 0.1, alpha: 1) }

    // MARK: Bereiche

    private var PhotoAspect: CGFloat? {
        guard let Photo = Page.Photo, Photo.PixelWidth > 0, Photo.PixelHeight > 0 else { return nil }
        return CGFloat(Photo.PixelWidth) / CGFloat(Photo.PixelHeight)
    }

    /// Sichtbarer Fotobereich
    var PhotoRect: CGRect {
        if IsLandscape {
            guard let Aspect = PhotoAspect else { return CGRect(origin: .zero, size: Size) }
            // Volle Seitenhöhe. Nur sehr breite Fotos (16:9, Panorama) werden in die Breite eingepasst,
            // weil sonst zu viel vom Bild verloren ginge.
            let IsWide = Aspect > Size.width / Size.height * Self.MaxCrop
            let Height = IsWide ? Size.width / Aspect : Size.height
            let Width = min(Size.width, Height * Aspect)
            return CGRect(x: (Size.width - Width) / 2, y: (Size.height - Height) / 2, width: Width, height: Height)
        }
        if IsFull {
            let Aspect = PhotoAspect ?? 4 / 3
            let MaxHeight = Size.width / Self.MaxFullAspect
            // Nur sehr schmale Fotos (z. B. 9:16) werden ganz gezeigt und behalten links und rechts einen Rand
            let IsNarrow = Aspect * Self.MaxFullCrop < Self.MaxFullAspect
            let Height = min(Size.width / Aspect, MaxHeight)
            let Width = IsNarrow ? Height * Aspect : Size.width
            return CGRect(x: (Size.width - Width) / 2, y: 0, width: Width, height: Height)
        }
        // Ohne Foto wird Platz für ein Querformatfoto (4:3) freigehalten
        let Aspect = PhotoAspect ?? 4 / 3
        // Höchstens quadratischer Fotobereich, damit unter Hochformatfotos Platz für den Text bleibt
        let Height = min(ContentWidth / Aspect, ContentWidth)
        let Width = Height * Aspect
        let Top = Page.IsTitle ? (Size.height - Height) / 2 : Self.Margin
        return CGRect(x: (Size.width - Width) / 2, y: Top, width: Width, height: Height)
    }

    /// Lage des ganzen Fotos; ragt es über PhotoRect hinaus, wird es dort abgeschnitten
    var ImageRect: CGRect {
        guard let Aspect = PhotoAspect else { return PhotoRect }
        let Width = max(PhotoRect.width, PhotoRect.height * Aspect)
        let Height = Width / Aspect
        return CGRect(x: PhotoRect.midX - Width / 2, y: PhotoRect.midY - Height / 2, width: Width, height: Height)
    }

    var InfoRect: CGRect {
        if Format != .Portrait {
            return CGRect(x: PhotoRect.minX + 14, y: PhotoRect.maxY - 12 - Self.InfoHeight,
                          width: PhotoRect.width - 28, height: Self.InfoHeight)
        }
        return CGRect(x: Self.Margin, y: PhotoRect.maxY + 7, width: ContentWidth, height: Self.InfoHeight)
    }

    /// Platz, der dem Text höchstens zur Verfügung steht
    private var TextSpace: CGRect {
        if TextGrowsUp {
            let Height: CGFloat = 150
            return CGRect(x: PhotoRect.minX + 24, y: PhotoRect.maxY - 24 - Height, width: PhotoRect.width - 48, height: Height)
        }
        if IsFull {
            // Unter hohen Fotos ist wenig Platz, dann schrumpfen auch die Abstände
            let Above = min(Page.IsTitle ? 26 : 16, Rest * 0.2)
            let Below = min(Self.Margin, Rest * 0.25)
            return CGRect(x: Self.Margin, y: PhotoRect.maxY + Above, width: ContentWidth, height: Rest - Above - Below)
        }
        let Top = PhotoRect.maxY + (Page.IsTitle ? 26 : 7 + Self.InfoHeight + 16)
        return CGRect(x: Self.Margin, y: Top, width: ContentWidth, height: Size.height - Self.Margin - Top)
    }

    var TextRect: CGRect {
        let Space = TextSpace
        guard TextGrowsUp else { return Space }
        // Der Titel steht unten auf dem Foto und wächst nach oben
        let Height = min(Space.height, ceil(TextHeight(FittedText.PointSize)) + 2)
        return CGRect(x: Space.minX, y: Space.maxY - Height, width: Space.width, height: Height)
    }

    /// Dunkler Verlauf hinter der Schrift auf dem Foto
    var ShadeRect: CGRect {
        let Top = max(PhotoRect.minY, Page.IsTitle ? TextRect.minY - 60 : InfoRect.minY - 32)
        return CGRect(x: PhotoRect.minX, y: Top, width: PhotoRect.width, height: PhotoRect.maxY - Top)
    }
    var HasShade: Bool { Page.IsTitle ? IsTextOnPhoto && !Page.Content.isEmpty : IsInfoOnPhoto && !InfoText.isEmpty }
    static let ShadeStrength: CGFloat = 0.6

    // MARK: Schrift

    // Helvetica Neue läuft in jeder Größe gleich, daher stimmen die Zeilenumbrüche in Editor und PDF überein
    static func BodyFont(_ PointSize: CGFloat) -> UIFont {
        UIFont(name: "HelveticaNeue", size: PointSize) ?? .systemFont(ofSize: PointSize)
    }

    static func TitleFont(_ PointSize: CGFloat) -> UIFont {
        UIFont(name: "HelveticaNeue-Medium", size: PointSize) ?? .systemFont(ofSize: PointSize, weight: .medium)
    }

    func TextFont(_ PointSize: CGFloat) -> UIFont {
        Page.IsTitle ? Self.TitleFont(PointSize) : Self.BodyFont(PointSize)
    }

    static func Attributes(_ Font: UIFont, _ Color: UIColor, Centered: Bool) -> [NSAttributedString.Key: Any] {
        let Style = NSMutableParagraphStyle()
        Style.alignment = Centered ? .center : .left
        return [.font: Font, .foregroundColor: Color, .paragraphStyle: Style]
    }

    private func TextHeight(_ PointSize: CGFloat) -> CGFloat {
        // Eine leere letzte Zeile zählt mit, damit der Cursor beim Tippen Platz hat
        let Content = Page.Content.isEmpty || Page.Content.hasSuffix("\n") ? Page.Content + "x" : Page.Content
        return (Content as NSString).boundingRect(
            with: CGSize(width: TextSpace.width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: Self.Attributes(TextFont(PointSize), TextColor, Centered: Page.IsTitle),
            context: nil).height
    }

    /// Größte Schrift, mit der der Text in seinen Bereich passt. Fits ist false, wenn er selbst in der kleinsten zu lang ist.
    var FittedText: (PointSize: CGFloat, Fits: Bool) {
        let Largest: CGFloat = Page.IsTitle ? 36 : 12
        let Smallest: CGFloat = Page.IsTitle ? 14 : 8
        let Available = TextSpace.height
        var PointSize = Largest
        while true {
            if TextHeight(PointSize) <= Available { return (PointSize, true) }
            if PointSize <= Smallest { return (Smallest, false) }
            PointSize = max(Smallest, PointSize - (Page.IsTitle ? 2 : 0.5))
        }
    }

    /// Die Infozeile bleibt einzeilig; lange Ortsnamen werden etwas kleiner gesetzt
    var InfoPointSize: CGFloat {
        let Regular: CGFloat = Format != .Portrait ? 9.5 : 8.5
        let Width = (InfoText as NSString).size(withAttributes: [.font: Self.BodyFont(Regular)]).width
        return Width <= InfoRect.width ? Regular : max(5, Regular * InfoRect.width / Width * 0.99)
    }
}
