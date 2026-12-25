import SwiftUI

/// Speichert jedes Fotobuch in einem eigenen Ordner: book.json (Aufbau und Texte) und Photos/ (Bildkopien)
@MainActor
final class BookStore: ObservableObject {
    @Published private(set) var Books: [Book] = []
    @Published var ErrorText: String?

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
    func Save(_ Item: Book) -> Bool {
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
        return true
    }

    func Delete(_ Item: Book) {
        do {
            try FileManager.default.removeItem(at: Self.Folder(Item.id))
            Books.removeAll { $0.id == Item.id }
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
