import Foundation

// Abgleich der Fotobücher zwischen Geräten. Dieser Teil kennt iCloud nicht, sondern nur einen gemeinsamen Ordner,
// und wird deshalb auch automatisch getestet (Tests/Sync/main.swift).
//
// Aufbau des gemeinsamen Ordners:
//   Books/<ID>/book.json      Fotobuch mit Versionskennung und den Kennungen aller Vorgänger
//   Books/<ID>/Photos/*.jpg   Bildkopien (werden nie verändert, nur hinzugefügt oder entfernt)
//   Deleted/<ID>              Merker für gelöschte Fotobücher

struct SyncEnvelope: Codable {
    var Content: Book
    var Revision: UUID
    var Ancestors: [UUID]
    /// Fotos, die schon beim Hochladen fehlten; darauf muss kein Gerät warten
    var Missing: [String] = []
}

/// Stand eines Fotobuchs beim letzten Abgleich auf diesem Gerät
struct SyncState: Codable {
    var Revision: UUID
    var Ancestors: [UUID]
    var ModifiedAt: Date
}

/// Gemeinsamer Ordner; Pfade sind relativ
protocol RemoteFolder: Sendable {
    /// Alle Dateien; true, wenn der Inhalt auf diesem Gerät schon vorliegt
    func List() throws -> [String: Bool]
    func RequestDownload(_ Path: String)
    func Read(_ Path: String) throws -> Data
    func Write(_ Raw: Data, _ Path: String) throws
    func Upload(_ Source: URL, _ Path: String) throws
    func Download(_ Path: String, _ Target: URL) throws
    func Remove(_ Path: String) throws
}

/// Fotobücher dieses Geräts. Änderungen werden nur übernommen, wenn das Buch noch den erwarteten Stand hat.
protocol LocalLibrary: AnyObject, Sendable {
    func AllBooks() async -> [Book]
    func IsOpen(_ BookId: UUID) async -> Bool
    /// Expected ist leer, wenn das Buch hier noch nicht vorhanden ist
    func ApplyRemote(_ Item: Book, Photos: URL, Expected: Date?) async throws -> Bool
    func RemoveRemotelyDeleted(_ BookId: UUID, Expected: Date) async -> Bool
    /// Legt eine Kopie unter neuer Kennung an, damit bei gleichzeitigen Änderungen nichts verloren geht
    func KeepCopy(_ Item: Book, Expected: Date) async throws -> Bool
}

/// Merker auf dem Gerät: letzter Abgleich je Buch und noch nicht übermittelte Löschungen
struct SyncRecords: Sendable {
    let Folder: URL

    private var States: URL { Folder.appendingPathComponent("States", isDirectory: true) }
    private var Deletions: URL { Folder.appendingPathComponent("Deletions", isDirectory: true) }
    var Incoming: URL { Folder.appendingPathComponent("Incoming", isDirectory: true) }

    func State(_ BookId: UUID) -> SyncState? {
        guard let Raw = try? Data(contentsOf: States.appendingPathComponent(BookId.uuidString)) else { return nil }
        return try? JSONDecoder().decode(SyncState.self, from: Raw)
    }

    func SetState(_ BookId: UUID, _ Value: SyncState?) throws {
        let File = States.appendingPathComponent(BookId.uuidString)
        if let Value {
            try FileManager.default.createDirectory(at: States, withIntermediateDirectories: true)
            try JSONEncoder().encode(Value).write(to: File, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: File)
        }
    }

    func AddDeletion(_ BookId: UUID) throws {
        try FileManager.default.createDirectory(at: Deletions, withIntermediateDirectories: true)
        try Data().write(to: Deletions.appendingPathComponent(BookId.uuidString))
    }

    func ClearDeletion(_ BookId: UUID) {
        try? FileManager.default.removeItem(at: Deletions.appendingPathComponent(BookId.uuidString))
    }

    var PendingDeletions: [UUID] {
        ((try? FileManager.default.contentsOfDirectory(atPath: Deletions.path)) ?? []).compactMap { UUID(uuidString: $0) }
    }

    /// Nach einem Wechsel der Apple-ID gelten die alten Merker nicht mehr
    func Reset() { try? FileManager.default.removeItem(at: Folder) }
}

struct SyncResult: Sendable {
    /// Fotobücher, deren Dateien noch aus iCloud geladen werden
    var Waiting = 0
    var ErrorText: String?
}

actor SyncEngine {
    private let Remote: RemoteFolder
    /// Ordner mit den Fotobüchern dieses Geräts
    private let LocalFolder: URL
    private let Records: SyncRecords
    private let Library: LocalLibrary

    private var Files: [String: Bool] = [:]
    private var Result = SyncResult()

    init(Remote: RemoteFolder, LocalFolder: URL, Records: SyncRecords, Library: LocalLibrary) {
        self.Remote = Remote
        self.LocalFolder = LocalFolder
        self.Records = Records
        self.Library = Library
    }

    private func JsonPath(_ BookId: UUID) -> String { "Books/\(BookId.uuidString)/book.json" }
    private func PhotoPath(_ BookId: UUID, _ FileName: String) -> String { "Books/\(BookId.uuidString)/Photos/\(FileName)" }
    private func DeletedPath(_ BookId: UUID) -> String { "Deleted/\(BookId.uuidString)" }
    private func LocalPhoto(_ BookId: UUID, _ FileName: String) -> URL {
        LocalFolder.appendingPathComponent(BookId.uuidString).appendingPathComponent("Photos").appendingPathComponent(FileName)
    }
    private func PhotoNames(_ Item: Book) -> Set<String> { Set(Item.Pages.compactMap { $0.Photo?.FileName }) }
    private func Exists(_ File: URL) -> Bool { FileManager.default.fileExists(atPath: File.path) }

    func Run() async -> SyncResult {
        Result = SyncResult()
        do { Files = try Remote.List() } catch {
            Result.ErrorText = error.localizedDescription
            return Result
        }
        for BookId in Records.PendingDeletions { Attempt { try SendDeletion(BookId) } }

        let Books = await Library.AllBooks()
        for Item in Books {
            do { try await Sync(Item) } catch { Result.ErrorText = error.localizedDescription }
        }

        let Known = Set(Books.map(\.id))
        for Path in Files.keys.sorted() {
            let Parts = Path.split(separator: "/")
            guard Parts.count == 3, Parts[0] == "Books", Parts[2] == "book.json", let BookId = UUID(uuidString: String(Parts[1])),
                  !Known.contains(BookId), Files[DeletedPath(BookId)] == nil else { continue }
            do {
                if let Item = try ReadRemote(BookId) { _ = try await Pull(Item, BookId, Expected: nil) }
            } catch { Result.ErrorText = error.localizedDescription }
        }
        return Result
    }

    private func Attempt(_ Work: () throws -> Void) {
        do { try Work() } catch { Result.ErrorText = error.localizedDescription }
    }

    private func SendDeletion(_ BookId: UUID) throws {
        try Remote.Write(Data("deleted".utf8), DeletedPath(BookId))
        Files[DeletedPath(BookId)] = true
        let Prefix = "Books/\(BookId.uuidString)"
        if Files.keys.contains(where: { $0.hasPrefix(Prefix + "/") }) { try Remote.Remove(Prefix) }
        Files = Files.filter { !$0.key.hasPrefix(Prefix + "/") }
        try Records.SetState(BookId, nil)
        Records.ClearDeletion(BookId)
    }

    /// Leer, solange die Datei noch geladen wird
    private func ReadRemote(_ BookId: UUID) throws -> SyncEnvelope? {
        let Path = JsonPath(BookId)
        guard Files[Path] == true else {
            Remote.RequestDownload(Path)
            Result.Waiting += 1
            return nil
        }
        return try JSONDecoder().decode(SyncEnvelope.self, from: Remote.Read(Path))
    }

    private func Sync(_ Item: Book) async throws {
        let State = Records.State(Item.id)
        let IsDirty = State?.ModifiedAt != Item.ModifiedAt

        if Files[DeletedPath(Item.id)] != nil {
            if let State, !IsDirty {
                if await Library.RemoveRemotelyDeleted(Item.id, Expected: State.ModifiedAt) { try Records.SetState(Item.id, nil) }
                return
            }
            // Hier wurde nach der Löschung noch weitergearbeitet: Das Buch bleibt erhalten
            try Remote.Remove(DeletedPath(Item.id))
            Files[DeletedPath(Item.id)] = nil
        }
        guard Files[JsonPath(Item.id)] != nil else {
            // War es schon abgeglichen und ist unverändert, wurde es wohl gelöscht; der Merker dazu folgt noch
            if IsDirty { try Push(Item, State) }
            return
        }
        guard let Other = try ReadRemote(Item.id) else { return }

        guard let State else {
            if Other.Content.ModifiedAt == Item.ModifiedAt {
                try Records.SetState(Item.id, SyncState(Revision: Other.Revision, Ancestors: Other.Ancestors, ModifiedAt: Item.ModifiedAt))
            } else {
                try await Resolve(Item, Other)
            }
            return
        }
        if Other.Revision == State.Revision {
            if IsDirty { try Push(Item, State) } else { try UploadPhotos(Item) }
        } else if State.Ancestors.contains(Other.Revision) {
            // Im gemeinsamen Ordner liegt wieder ein älterer Stand
            try Push(Item, State)
        } else if !IsDirty && Other.Ancestors.contains(State.Revision) {
            _ = try await Pull(Other, Item.id, Expected: Item.ModifiedAt)
        } else {
            try await Resolve(Item, Other)
        }
    }

    /// Auf beiden Geräten geändert: der gemeinsame Stand gilt, der hiesige bleibt als Kopie erhalten
    private func Resolve(_ Item: Book, _ Other: SyncEnvelope) async throws {
        let IsSame = Other.Content.Pages == Item.Pages && Other.Content.Format == Item.Format
        if !IsSame {
            // Nicht unter der Hand austauschen; nach dem Schließen geht es weiter
            if await Library.IsOpen(Item.id) { return }
            guard try Stage(Other, Item.id) else { return }
            guard try await Library.KeepCopy(Item, Expected: Item.ModifiedAt) else { return }
        }
        _ = try await Pull(Other, Item.id, Expected: Item.ModifiedAt)
    }

    @discardableResult
    private func UploadPhotos(_ Item: Book) throws -> [String] {
        var Missing: [String] = []
        for FileName in PhotoNames(Item).sorted() where Files[PhotoPath(Item.id, FileName)] == nil {
            let Source = LocalPhoto(Item.id, FileName)
            if Exists(Source) {
                try Remote.Upload(Source, PhotoPath(Item.id, FileName))
                Files[PhotoPath(Item.id, FileName)] = true
            } else {
                Missing.append(FileName)
            }
        }
        return Missing
    }

    private func Push(_ Item: Book, _ State: SyncState?) throws {
        // Erst die Fotos, dann der Text: So verweist book.json nur auf bereits vorhandene Fotos
        let Missing = try UploadPhotos(Item)
        let Ancestors = State.map { Array(($0.Ancestors + [$0.Revision]).suffix(500)) } ?? []
        let Envelope = SyncEnvelope(Content: Item, Revision: UUID(), Ancestors: Ancestors, Missing: Missing)
        try Remote.Write(JSONEncoder().encode(Envelope), JsonPath(Item.id))
        Files[JsonPath(Item.id)] = true
        try Records.SetState(Item.id, SyncState(Revision: Envelope.Revision, Ancestors: Ancestors, ModifiedAt: Item.ModifiedAt))

        let Used = Set(PhotoNames(Item).map { PhotoPath(Item.id, $0) })
        for Path in Files.keys where Path.hasPrefix("Books/\(Item.id.uuidString)/Photos/") && !Used.contains(Path) {
            try? Remote.Remove(Path)
            Files[Path] = nil
        }
    }

    /// Holt fehlende Fotos in einen Zwischenordner. False, solange noch nicht alle da sind.
    private func Stage(_ Other: SyncEnvelope, _ BookId: UUID) throws -> Bool {
        let Target = Records.Incoming.appendingPathComponent(BookId.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: Target, withIntermediateDirectories: true)
        var IsComplete = true
        for FileName in PhotoNames(Other.Content) {
            let Staged = Target.appendingPathComponent(FileName)
            if Exists(LocalPhoto(BookId, FileName)) || Exists(Staged) { continue }
            let Path = PhotoPath(BookId, FileName)
            if Files[Path] == true {
                try Remote.Download(Path, Staged)
            } else if Files[Path] == false {
                Remote.RequestDownload(Path)
                IsComplete = false
            } else if !Other.Missing.contains(FileName) {
                IsComplete = false
            }
        }
        if !IsComplete { Result.Waiting += 1 }
        return IsComplete
    }

    private func Pull(_ Other: SyncEnvelope, _ BookId: UUID, Expected: Date?) async throws -> Bool {
        guard Other.Content.id == BookId, !Other.Content.Pages.isEmpty, try Stage(Other, BookId) else { return false }
        let Staged = Records.Incoming.appendingPathComponent(BookId.uuidString, isDirectory: true)
        guard try await Library.ApplyRemote(Other.Content, Photos: Staged, Expected: Expected) else { return false }
        try Records.SetState(BookId, SyncState(Revision: Other.Revision, Ancestors: Other.Ancestors, ModifiedAt: Other.Content.ModifiedAt))
        try? FileManager.default.removeItem(at: Staged)
        return true
    }
}

/// Gewöhnlicher Ordner als gemeinsamer Speicher (für Tests)
struct PlainFolder: RemoteFolder {
    let Root: URL

    private func Target(_ Path: String) -> URL { Root.appendingPathComponent(Path) }

    private func MakeParent(_ File: URL) throws {
        try FileManager.default.createDirectory(at: File.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    func List() throws -> [String: Bool] {
        var Found: [String: Bool] = [:]
        for case let Path as String in FileManager.default.enumerator(atPath: Root.path) ?? FileManager.DirectoryEnumerator() {
            var IsFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: Target(Path).path, isDirectory: &IsFolder), !IsFolder.boolValue { Found[Path] = true }
        }
        return Found
    }

    func RequestDownload(_ Path: String) {}
    func Read(_ Path: String) throws -> Data { try Data(contentsOf: Target(Path)) }

    func Write(_ Raw: Data, _ Path: String) throws {
        try MakeParent(Target(Path))
        try Raw.write(to: Target(Path), options: .atomic)
    }

    func Upload(_ Source: URL, _ Path: String) throws {
        try MakeParent(Target(Path))
        if !FileManager.default.fileExists(atPath: Target(Path).path) { try FileManager.default.copyItem(at: Source, to: Target(Path)) }
    }

    func Download(_ Path: String, _ Destination: URL) throws { try FileManager.default.copyItem(at: Target(Path), to: Destination) }
    func Remove(_ Path: String) throws { try FileManager.default.removeItem(at: Target(Path)) }
}
