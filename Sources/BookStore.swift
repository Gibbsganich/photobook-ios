import SwiftUI

/// Der geöffnete Editor; nimmt Änderungen von anderen Geräten nur an, wenn hier gerade nichts in Arbeit ist
@MainActor
protocol OpenEditor: AnyObject {
    var BookId: UUID { get }
    var CanReplace: Bool { get }
    func Replace(_ Item: Book)
}

/// Speichert jedes Fotobuch in einem eigenen Ordner: book.json (Aufbau und Texte) und Photos/ (Bildkopien)
@MainActor
final class BookStore: ObservableObject {
    @Published private(set) var Books: [Book] = []
    @Published var ErrorText: String?

    /// Meldet Änderungen auf diesem Gerät an den iCloud-Abgleich
    var OnChange: () -> Void = {}
    private weak var Editor: OpenEditor?

    nonisolated static let Records = SyncRecords(Folder: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Sync", isDirectory: true))

    nonisolated static let RootFolder: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Books", isDirectory: true)

    nonisolated static func Folder(_ BookId: UUID) -> URL {
        RootFolder.appendingPathComponent(BookId.uuidString, isDirectory: true)
    }

    nonisolated static func PhotoFolder(_ BookId: UUID) -> URL {
        Folder(BookId).appendingPathComponent("Photos", isDirectory: true)
    }

    nonisolated static func PhotoUrl(_ BookId: UUID, _ FileName: String) -> URL {
        PhotoFolder(BookId).appendingPathComponent(FileName)
    }

    init() { Load() }

    private func Load() {
        let Folders = (try? FileManager.default.contentsOfDirectory(at: Self.RootFolder, includingPropertiesForKeys: nil)) ?? []
        var Unreadable = 0
        var Loaded: [Book] = []
        for Folder in Folders where UUID(uuidString: Folder.lastPathComponent) != nil {
            let File = Folder.appendingPathComponent("book.json")
            if let Raw = try? Data(contentsOf: File), let Item = try? JSONDecoder().decode(Book.self, from: Raw), !Item.Pages.isEmpty {
                Loaded.append(Item)
            } else {
                Unreadable += 1
            }
        }
        Books = Loaded.sorted { $0.ModifiedAt > $1.ModifiedAt }
        if Unreadable > 0 {
            ErrorText = "\(Unreadable) Fotobuch/Fotobücher konnten nicht gelesen werden. Die Dateien wurden nicht verändert."
        }
    }

    func Find(_ BookId: UUID) -> Book? { Books.first { $0.id == BookId } }

    func Create(_ Format: PageFormat) -> Book? {
        let Item = Book(StoredFormat: Format)
        return Save(Item) ? Item : nil
    }

    @discardableResult
    func Save(_ Item: Book, IsLocalChange: Bool = true) -> Bool {
        do {
            try FileManager.default.createDirectory(at: Self.PhotoFolder(Item.id), withIntermediateDirectories: true)
            let Raw = try JSONEncoder().encode(Item)
            try Raw.write(to: Self.Folder(Item.id).appendingPathComponent("book.json"), options: .atomic)
        } catch {
            ErrorText = "Das Fotobuch konnte nicht gespeichert werden: \(error.localizedDescription)"
            return false
        }
        Books.removeAll { $0.id == Item.id }
        Books.append(Item)
        Books.sort { $0.ModifiedAt > $1.ModifiedAt }
        if IsLocalChange { OnChange() }
        return true
    }

    func Delete(_ Item: Book) {
        do {
            // Zuerst vormerken, sonst käme das Buch beim nächsten Abgleich zurück
            try Self.Records.AddDeletion(Item.id)
            do {
                try FileManager.default.removeItem(at: Self.Folder(Item.id))
            } catch {
                Self.Records.ClearDeletion(Item.id)
                throw error
            }
            Books.removeAll { $0.id == Item.id }
            OnChange()
        } catch {
            ErrorText = "Das Fotobuch konnte nicht gelöscht werden: \(error.localizedDescription)"
        }
    }

    /// Entfernt Bildkopien, die auf keiner Seite mehr verwendet werden
    func RemoveUnusedPhotos(_ Item: Book) {
        let Used = Set(Item.Pages.compactMap { $0.Photo?.FileName })
        let Files = (try? FileManager.default.contentsOfDirectory(at: Self.PhotoFolder(Item.id), includingPropertiesForKeys: nil)) ?? []
        for File in Files where !Used.contains(File.lastPathComponent) {
            try? FileManager.default.removeItem(at: File)
        }
    }
}

// MARK: Abgleich mit anderen Geräten

extension BookStore: LocalLibrary {
    func SetEditor(_ Value: OpenEditor) { Editor = Value }

    func ClearEditor(_ Value: OpenEditor) {
        guard Editor === Value else { return }
        Editor = nil
        // Zurückgestellte Änderungen jetzt übernehmen
        OnChange()
    }

    func AllBooks() async -> [Book] { Books }

    func IsOpen(_ BookId: UUID) async -> Bool { Editor?.BookId == BookId }

    func ApplyRemote(_ Item: Book, Photos: URL, Expected: Date?) async throws -> Bool {
        guard Find(Item.id)?.ModifiedAt == Expected else { return false }
        // Zwischenzeitlich hier gelöscht
        if Expected == nil && Self.Records.PendingDeletions.contains(Item.id) { return false }
        let Opened = Editor?.BookId == Item.id ? Editor : nil
        if let Opened, !Opened.CanReplace { return false }

        try FileManager.default.createDirectory(at: Self.PhotoFolder(Item.id), withIntermediateDirectories: true)
        for File in (try? FileManager.default.contentsOfDirectory(at: Photos, includingPropertiesForKeys: nil)) ?? [] {
            let Target = Self.PhotoUrl(Item.id, File.lastPathComponent)
            if !FileManager.default.fileExists(atPath: Target.path) { try FileManager.default.moveItem(at: File, to: Target) }
        }
        guard Save(Item, IsLocalChange: false) else { return false }
        RemoveUnusedPhotos(Item)
        Opened?.Replace(Item)
        return true
    }

    func RemoveRemotelyDeleted(_ BookId: UUID, Expected: Date) async -> Bool {
        guard Editor?.BookId != BookId, Find(BookId)?.ModifiedAt == Expected else { return false }
        do { try FileManager.default.removeItem(at: Self.Folder(BookId)) } catch { return false }
        Books.removeAll { $0.id == BookId }
        return true
    }

    func KeepCopy(_ Item: Book, Expected: Date) async throws -> Bool {
        guard Editor?.BookId != Item.id, Find(Item.id)?.ModifiedAt == Expected else { return false }
        let Copy = Item.ConflictCopy()
        try FileManager.default.createDirectory(at: Self.Folder(Copy.id), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: Self.PhotoFolder(Item.id).path) {
            try FileManager.default.copyItem(at: Self.PhotoFolder(Item.id), to: Self.PhotoFolder(Copy.id))
        }
        guard Save(Copy) else { return false }
        ErrorText = "„\(Item.Title)“ wurde auf zwei Geräten gleichzeitig geändert. Die Fassung dieses Geräts ist als „\(Copy.Title)“ gespeichert."
        return true
    }
}
