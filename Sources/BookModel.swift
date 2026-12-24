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

struct Book: Codable, Hashable, Identifiable {
    var id = UUID()
    var FormatVersion = 1
    var CreatedAt = Date()
    var ModifiedAt = Date()
    /// Die erste Seite ist immer die Titelseite
    var Pages: [BookPage] = [BookPage(IsTitle: true)]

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

    var PageCountText: String { Pages.count == 1 ? "1 Seite" : "\(Pages.count) Seiten" }
}
