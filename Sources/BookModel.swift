import Foundation

/// Foto auf einer Seite: Kopie im Ordner des Fotobuchs samt den Bilddaten für die Infozeile
struct PagePhoto: Codable, Hashable {
    var FileName: String
    var PixelWidth: Int
    var PixelHeight: Int
    /// Kennung in der Fotomediathek (nur um bereits verwendete Fotos zu markieren)
    var AssetId: String?
    /// Aufnahmezeit am Aufnahmeort, fertig formatiert
    var DateText: String?
    var Latitude: Double?
    var Longitude: Double?
    /// Meter über dem Meer
    var Altitude: Double?
    /// Ortsname, aus den Koordinaten ermittelt
    var Place: String?

    var NeedsPlace: Bool { Place == nil && Latitude != nil && Longitude != nil }

    var InfoText: String {
        var Parts: [String] = []
        if let DateText { Parts.append(DateText) }
        if let Place, !Place.isEmpty { Parts.append(Place) }
        if let Altitude {
            Parts.append("\(Int(Altitude.rounded()).formatted(.number.locale(Locale(identifier: "de_DE")))) m ü. d. M.")
        }
        return Parts.joined(separator: "  ·  ")
    }
}

struct BookPage: Codable, Hashable, Identifiable {
    var id = UUID()
    var IsTitle = false
    var Photo: PagePhoto?
    /// Kommentar bzw. auf der Titelseite der Titel
    var Content = ""

    var IsEmpty: Bool { Photo == nil && Content.isEmpty }
}

/// Seitenformat eines Fotobuchs; wird beim Anlegen festgelegt
enum PageFormat: String, Codable, Hashable, CaseIterable, Identifiable {
    case Portrait, PortraitFull, Landscape

    var id: String { rawValue }
    var IsLandscape: Bool { self == .Landscape }

    var Title: String {
        switch self {
        case .Portrait: return "Hochformat"
        case .PortraitFull: return "Hochformat randlos"
        case .Landscape: return "Querformat"
        }
    }

    var Symbol: String {
        switch self {
        case .Portrait: return "rectangle.portrait"
        case .PortraitFull: return "rectangle.portrait.tophalf.inset.filled"
        case .Landscape: return "rectangle"
        }
    }

    /// Längste Seite der gespeicherten Bildkopien: reicht jeweils für den Druck mit über 300 dpi
    var MaxPixel: Int { self == .Portrait ? 3000 : 4000 }
}

struct Book: Codable, Hashable, Identifiable {
    var id = UUID()
    var FormatVersion = 1
    /// Fehlt bei Fotobüchern aus Version 1.0, diese sind im Hochformat
    var StoredFormat: PageFormat?
    var CreatedAt = Date()
    var ModifiedAt = Date()
    /// Die erste Seite ist immer die Titelseite
    var Pages: [BookPage] = [BookPage(IsTitle: true)]

    var Format: PageFormat { StoredFormat ?? .Portrait }

    var Title: String {
        let Name = (Pages.first?.Content ?? "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return Name.isEmpty ? "Ohne Titel" : Name
    }

    /// Titel ohne Zeichen, die in Dateinamen nicht erlaubt sind
    var PdfName: String {
        var Result = Title
        for Bad in ["/", ":", "\\"] { Result = Result.replacingOccurrences(of: Bad, with: "-") }
        while Result.hasPrefix(".") { Result.removeFirst() }
        Result = String(Result.prefix(80)).trimmingCharacters(in: .whitespaces)
        return Result.isEmpty ? "Fotobuch" : Result
    }

    /// Kopie unter neuer Kennung für gleichzeitige Änderungen auf zwei Geräten
    func ConflictCopy() -> Book {
        var Copy = self
        Copy.id = UUID()
        Copy.Pages[0].Content = Copy.Pages[0].Content.isEmpty ? "Kopie" : Copy.Pages[0].Content + " (Kopie)"
        return Copy
    }

    var PageCountText: String { Pages.count == 1 ? "1 Seite" : "\(Pages.count) Seiten" }
}
