import UIKit
import Photos
import ImageIO
import UniformTypeIdentifiers
import CoreLocation

struct PhotoImportError: LocalizedError {
    let Message: String
    var errorDescription: String? { Message }
}

/// Holt Fotos aus der Mediathek, legt eine Kopie im Fotobuch an und liest die Bilddaten aus
enum PhotoImporter {
    static func Import(AssetId: String, BookId: UUID, MaxPixel: Int) async throws -> PagePhoto {
        guard let Asset = PHAsset.fetchAssets(withLocalIdentifiers: [AssetId], options: nil).firstObject else {
            throw PhotoImportError(Message: "Das Foto wurde in der Mediathek nicht gefunden.")
        }
        let Raw = try await LoadData(Asset)
        let AssetDate = Asset.creationDate
        let AssetLocation = Asset.location
        return try await Task.detached(priority: .userInitiated) {
            var Photo = try Store(Raw, BookId: BookId, MaxPixel: MaxPixel, AssetDate: AssetDate, AssetLocation: AssetLocation)
            Photo.AssetId = AssetId
            return Photo
        }.value
    }

    /// Für Bilder, die aus einer anderen App hereingezogen werden
    static func Import(Raw: Data, BookId: UUID, MaxPixel: Int) async throws -> PagePhoto {
        try await Task.detached(priority: .userInitiated) {
            try Store(Raw, BookId: BookId, MaxPixel: MaxPixel, AssetDate: nil, AssetLocation: nil)
        }.value
    }

    /// Für Aufnahmen mit der Kamera der App
    static func Import(Picture: UIImage, TakenAt: Date, Location: CLLocation?, BookId: UUID, MaxPixel: Int) async throws -> PagePhoto {
        try await Task.detached(priority: .userInitiated) {
            guard let Raw = Picture.jpegData(compressionQuality: 0.95) else {
                throw PhotoImportError(Message: "Die Aufnahme konnte nicht gespeichert werden.")
            }
            return try Store(Raw, BookId: BookId, MaxPixel: MaxPixel, AssetDate: TakenAt, AssetLocation: Location)
        }.value
    }

    private static func LoadData(_ Asset: PHAsset) async throws -> Data {
        let Options = PHImageRequestOptions()
        Options.version = .current
        Options.deliveryMode = .highQualityFormat
        Options.isNetworkAccessAllowed = true
        return try await withCheckedThrowingContinuation { Continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: Asset, options: Options) { Raw, _, _, Info in
                if let Raw {
                    Continuation.resume(returning: Raw)
                } else {
                    let Reason = (Info?[PHImageErrorKey] as? Error)?.localizedDescription ?? "Unbekannter Fehler"
                    Continuation.resume(throwing: PhotoImportError(Message: "Das Foto konnte nicht geladen werden. Liegt es in iCloud, wird eine Internetverbindung benötigt. (\(Reason))"))
                }
            }
        }
    }

    private static func Store(_ Raw: Data, BookId: UUID, MaxPixel: Int, AssetDate: Date?, AssetLocation: CLLocation?) throws -> PagePhoto {
        guard let Source = CGImageSourceCreateWithData(Raw as CFData, nil) else {
            throw PhotoImportError(Message: "Das Bildformat wird nicht unterstützt.")
        }
        // Gedreht und verkleinert; kleinere Bilder werden nicht vergrößert
        let Options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: MaxPixel
        ]
        guard let Picture = CGImageSourceCreateThumbnailAtIndex(Source, 0, Options as CFDictionary) else {
            throw PhotoImportError(Message: "Das Bild konnte nicht gelesen werden.")
        }
        let FileName = UUID().uuidString + ".jpg"
        try FileManager.default.createDirectory(at: BookStore.PhotoFolder(BookId), withIntermediateDirectories: true)
        let Target = BookStore.PhotoUrl(BookId, FileName)
        guard let Destination = CGImageDestinationCreateWithURL(Target as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw PhotoImportError(Message: "Das Foto konnte nicht gespeichert werden.")
        }
        CGImageDestinationAddImage(Destination, Picture, [
            kCGImageDestinationLossyCompressionQuality: 0.88,
            kCGImageDestinationOptimizeColorForSharing: true
        ] as CFDictionary)
        guard CGImageDestinationFinalize(Destination) else {
            throw PhotoImportError(Message: "Das Foto konnte nicht gespeichert werden. Ist noch genug Speicherplatz frei?")
        }

        let Properties = CGImageSourceCopyPropertiesAtIndex(Source, 0, nil) as? [CFString: Any] ?? [:]
        let Exif = Properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let Gps = Properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]

        var Photo = PagePhoto(FileName: FileName, PixelWidth: Picture.width, PixelHeight: Picture.height)
        Photo.DateText = DateText(Exif, AssetDate)
        if let AssetLocation, CLLocationCoordinate2DIsValid(AssetLocation.coordinate) {
            Photo.Latitude = AssetLocation.coordinate.latitude
            Photo.Longitude = AssetLocation.coordinate.longitude
        } else if AssetDate == nil,
                  let Latitude = Gps[kCGImagePropertyGPSLatitude] as? Double,
                  let Longitude = Gps[kCGImagePropertyGPSLongitude] as? Double {
            Photo.Latitude = (Gps[kCGImagePropertyGPSLatitudeRef] as? String) == "S" ? -Latitude : Latitude
            Photo.Longitude = (Gps[kCGImagePropertyGPSLongitudeRef] as? String) == "W" ? -Longitude : Longitude
        }
        // Höhe nur zusammen mit einem Standort (er kann in der Mediathek bewusst entfernt worden sein)
        if Photo.Latitude != nil {
            if let Altitude = Gps[kCGImagePropertyGPSAltitude] as? Double {
                let BelowSea = (Gps[kCGImagePropertyGPSAltitudeRef] as? Int) == 1
                Photo.Altitude = BelowSea ? -abs(Altitude) : Altitude
            } else if let AssetLocation, AssetLocation.altitude != 0 {
                Photo.Altitude = AssetLocation.altitude
            }
        }
        return Photo
    }

    /// Bevorzugt die Ortszeit der Kamera. Wurde das Datum in der Fotos-App geändert, gilt das geänderte Datum.
    private static func DateText(_ Exif: [CFString: Any], _ AssetDate: Date?) -> String? {
        let Output = DateFormatter()
        Output.locale = Locale(identifier: "de_DE")
        Output.dateFormat = "d. MMMM yyyy, HH:mm 'Uhr'"

        guard let Stamp = Exif[kCGImagePropertyExifDateTimeOriginal] as? String else {
            return AssetDate.map { Output.string(from: $0) }
        }
        let Input = DateFormatter()
        Input.locale = Locale(identifier: "en_US_POSIX")
        Input.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let Offset = (Exif[kCGImagePropertyExifOffsetTimeOriginal] as? String).flatMap(ParseOffset)
        let Zone = Offset.flatMap { TimeZone(secondsFromGMT: $0) } ?? .current
        Input.timeZone = Zone
        Output.timeZone = Zone
        guard let CameraDate = Input.date(from: Stamp) else {
            Output.timeZone = .current
            return AssetDate.map { Output.string(from: $0) }
        }
        if let AssetDate {
            // Ohne Zeitzone im Bild sind bis zu 26 Stunden Abweichung allein durch die Zeitzone möglich
            let Tolerance: TimeInterval = Offset == nil ? 26 * 3600 : 90
            if abs(AssetDate.timeIntervalSince(CameraDate)) > Tolerance { return Output.string(from: AssetDate) }
        }
        return Output.string(from: CameraDate)
    }

    /// "+02:00" → 7200
    private static func ParseOffset(_ Value: String) -> Int? {
        let Digits = Value.dropFirst().split(separator: ":").compactMap { Int($0) }
        guard Digits.count == 2, let Sign = Value.first, Sign == "+" || Sign == "-" else { return nil }
        return (Sign == "-" ? -1 : 1) * (Digits[0] * 3600 + Digits[1] * 60)
    }
}

/// Ortsname zu Koordinaten (Apple-Kartendienst, benötigt Internet)
enum PlaceFinder {
    static func Find(Latitude: Double, Longitude: Double) async -> String? {
        let Location = CLLocation(latitude: Latitude, longitude: Longitude)
        guard let Mark = try? await CLGeocoder()
            .reverseGeocodeLocation(Location, preferredLocale: Locale(identifier: "de_DE")).first else { return nil }
        let Town = Mark.locality ?? Mark.subAdministrativeArea ?? Mark.administrativeArea ?? Mark.inlandWater ?? Mark.ocean
        var Parts: [String] = []
        for Part in [Town, Mark.country] {
            if let Part, !Part.isEmpty, !Parts.contains(Part) { Parts.append(Part) }
        }
        return Parts.isEmpty ? nil : Parts.joined(separator: ", ")
    }
}
