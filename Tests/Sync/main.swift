import Foundation

// Prüft die Regeln des Abgleichs mit simulierten Geräten: swiftc Sources/BookModel.swift Sources/SyncEngine.swift Tests/Sync/main.swift

final class Device: LocalLibrary, @unchecked Sendable {
    let Root: URL
    let Records: SyncRecords
    var Books: [UUID: Book] = [:]
    var OpenId: UUID?
    var CanReplace = true

    init(_ Name: String, _ Base: URL) {
        Root = Base.appendingPathComponent(Name + "/Books")
        Records = SyncRecords(Folder: Base.appendingPathComponent(Name + "/Sync"))
    }

    func PhotoFolder(_ BookId: UUID) -> URL { Root.appendingPathComponent(BookId.uuidString + "/Photos") }

    func AllBooks() async -> [Book] { Array(Books.values) }
    func IsOpen(_ BookId: UUID) async -> Bool { OpenId == BookId }

    func ApplyRemote(_ Item: Book, Photos: URL, Expected: Date?) async throws -> Bool {
        guard Books[Item.id]?.ModifiedAt == Expected else { return false }
        if OpenId == Item.id && !CanReplace { return false }
        try FileManager.default.createDirectory(at: PhotoFolder(Item.id), withIntermediateDirectories: true)
        for File in try FileManager.default.contentsOfDirectory(at: Photos, includingPropertiesForKeys: nil) {
            try FileManager.default.moveItem(at: File, to: PhotoFolder(Item.id).appendingPathComponent(File.lastPathComponent))
        }
        Books[Item.id] = Item
        return true
    }

    func RemoveRemotelyDeleted(_ BookId: UUID, Expected: Date) async -> Bool {
        guard OpenId != BookId, Books[BookId]?.ModifiedAt == Expected else { return false }
        Books[BookId] = nil
        try? FileManager.default.removeItem(at: Root.appendingPathComponent(BookId.uuidString))
        return true
    }

    func KeepCopy(_ Item: Book, Expected: Date) async throws -> Bool {
        let Copy = Item.ConflictCopy()
        try FileManager.default.createDirectory(at: Root.appendingPathComponent(Copy.id.uuidString), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: PhotoFolder(Item.id).path) {
            try FileManager.default.copyItem(at: PhotoFolder(Item.id), to: PhotoFolder(Copy.id))
        }
        Books[Copy.id] = Copy
        return true
    }

    // Bedienung durch den Nutzer

    func AddBook(_ Title: String) -> UUID {
        var Item = Book()
        Item.Pages[0].Content = Title
        Books[Item.id] = Item
        return Item.id
    }

    func AddPhoto(_ BookId: UUID, _ Text: String) {
        let FileName = UUID().uuidString + ".jpg"
        try! FileManager.default.createDirectory(at: PhotoFolder(BookId), withIntermediateDirectories: true)
        try! Data(Text.utf8).write(to: PhotoFolder(BookId).appendingPathComponent(FileName))
        Books[BookId]!.Pages.append(BookPage(Photo: PagePhoto(FileName: FileName, PixelWidth: 4, PixelHeight: 3), Content: Text))
        Books[BookId]!.ModifiedAt = Date()
    }

    func Rename(_ BookId: UUID, _ Title: String) {
        Books[BookId]!.Pages[0].Content = Title
        Books[BookId]!.ModifiedAt = Date()
    }

    func Delete(_ BookId: UUID) {
        try! Records.AddDeletion(BookId)
        Books[BookId] = nil
        try? FileManager.default.removeItem(at: Root.appendingPathComponent(BookId.uuidString))
    }

    var Titles: [String] { Books.values.map(\.Title).sorted() }

    /// Alle Fotos vorhanden und mit richtigem Inhalt?
    var IsComplete: Bool {
        Books.values.allSatisfy { Item in
            Item.Pages.allSatisfy { Page in
                guard let Photo = Page.Photo else { return true }
                let Raw = try? Data(contentsOf: PhotoFolder(Item.id).appendingPathComponent(Photo.FileName))
                return Raw == Data(Page.Content.utf8)
            }
        }
    }

    @discardableResult
    func Sync(_ Remote: RemoteFolder) async -> SyncResult {
        let Outcome = await SyncEngine(Remote: Remote, LocalFolder: Root, Records: Records, Library: self).Run()
        if let Message = Outcome.ErrorText { Check(false, "Fehler beim Abgleich: \(Message)") }
        return Outcome
    }
}

/// Dateien, deren Inhalt noch nicht geladen ist
struct SlowFolder: RemoteFolder {
    let Inner: PlainFolder
    let Hidden: @Sendable (String) -> Bool?
    func List() throws -> [String: Bool] {
        var Found = try Inner.List()
        for Path in Found.keys { if let State = Hidden(Path) { Found[Path] = State } else { Found[Path] = nil } }
        return Found
    }
    func RequestDownload(_ Path: String) {}
    func Read(_ Path: String) throws -> Data { try Inner.Read(Path) }
    func Write(_ Raw: Data, _ Path: String) throws { try Inner.Write(Raw, Path) }
    func Upload(_ Source: URL, _ Path: String) throws { try Inner.Upload(Source, Path) }
    func Download(_ Path: String, _ Target: URL) throws { try Inner.Download(Path, Target) }
    func Remove(_ Path: String) throws { try Inner.Remove(Path) }
}

var Failures = 0
func Check(_ Condition: Bool, _ Text: String) {
    print(Condition ? "  ok      \(Text)" : "  FEHLER  \(Text)")
    if !Condition { Failures += 1 }
}

let Base = FileManager.default.temporaryDirectory.appendingPathComponent("SyncTest-" + UUID().uuidString)
var Number = 0
func Setup(_ Title: String) -> (Device, Device, PlainFolder) {
    Number += 1
    print("\(Number). \(Title)")
    let Place = Base.appendingPathComponent("\(Number)")
    try! FileManager.default.createDirectory(at: Place.appendingPathComponent("Cloud"), withIntermediateDirectories: true)
    return (Device("iPhone", Place), Device("iPad", Place), PlainFolder(Root: Place.appendingPathComponent("Cloud")))
}

do {
    let (Phone, Pad, Cloud) = Setup("Anlegen, weiterarbeiten, zurück")
    let Id = Phone.AddBook("Reise"); Phone.AddPhoto(Id, "eins"); Phone.AddPhoto(Id, "zwei")
    await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    Check(Pad.Books[Id] == Phone.Books[Id] && Pad.IsComplete, "Buch mit Fotos kommt an")
    Pad.AddPhoto(Id, "drei"); await Pad.Sync(Cloud); await Phone.Sync(Cloud)
    Check(Phone.Books[Id]?.Pages.count == 4 && Phone.IsComplete, "Ergänzung kommt zurück")
    let Before = try! Cloud.Read("Books/\(Id.uuidString)/book.json")
    await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    Check(try! Cloud.Read("Books/\(Id.uuidString)/book.json") == Before, "Ohne Änderung wird nichts geschrieben")
    Phone.Books[Id]!.Pages.remove(at: 1); Phone.Books[Id]!.ModifiedAt = Date()
    await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    Check(try! Cloud.List().keys.filter { $0.hasSuffix(".jpg") }.count == 2, "Entferntes Foto verschwindet aus iCloud")
    Check(Pad.Books[Id]?.Pages.count == 3 && Pad.IsComplete, "Entfernte Seite verschwindet auf dem iPad")
}
do {
    let (Phone, Pad, Cloud) = Setup("Beide ändern gleichzeitig")
    let Id = Phone.AddBook("Bau"); await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    Phone.AddPhoto(Id, "vom iPhone"); Pad.AddPhoto(Id, "vom iPad")
    await Phone.Sync(Cloud); await Pad.Sync(Cloud); await Pad.Sync(Cloud); await Phone.Sync(Cloud)
    Check(Pad.Titles == ["Bau", "Bau (Kopie)"] && Phone.Titles == Pad.Titles, "Beide Fassungen auf beiden Geräten")
    Check(Pad.Books[Id]?.Pages.last?.Content == "vom iPhone", "Gemeinsamer Stand bleibt das Original")
    Check(Phone.IsComplete && Pad.IsComplete, "Alle Fotos vorhanden")
    await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    Check(Phone.Books.count == 2 && Pad.Books.count == 2, "Keine weiteren Kopien")
}
do {
    let (Phone, Pad, Cloud) = Setup("Beide ohne Netz abgelegt, iCloud behält nur eine Fassung")
    let Id = Phone.AddBook("Bau"); await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    let Own = PlainFolder(Root: Cloud.Root.deletingLastPathComponent().appendingPathComponent("Own"))
    try! FileManager.default.copyItem(at: Cloud.Root, to: Own.Root)
    Phone.AddPhoto(Id, "vom iPhone"); await Phone.Sync(Cloud)
    Pad.AddPhoto(Id, "vom iPad"); await Pad.Sync(Own)
    // Das iPad sieht nun die Fassung des iPhones, seine eigene ist verworfen
    await Pad.Sync(Cloud); await Pad.Sync(Cloud); await Phone.Sync(Cloud)
    Check(Pad.Titles == ["Bau", "Bau (Kopie)"] && Phone.Titles == Pad.Titles, "Verworfene Fassung bleibt als Kopie erhalten")
    Check(Phone.IsComplete && Pad.IsComplete, "Alle Fotos vorhanden")
}
do {
    let (Phone, Pad, Cloud) = Setup("Löschen")
    let Id = Phone.AddBook("Weg"); let Other = Phone.AddBook("Bleibt"); await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    Pad.Delete(Id); await Pad.Sync(Cloud); await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    Check(Phone.Titles == ["Bleibt"] && Pad.Titles == ["Bleibt"], "Buch verschwindet überall und kommt nicht zurück")
    Phone.Rename(Other, "Weiter"); Pad.Delete(Other)
    await Pad.Sync(Cloud); await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    Check(Phone.Titles == ["Weiter"] && Pad.Titles == ["Weiter"], "Weiterbearbeitetes Buch überlebt die Löschung")
}
do {
    let (Phone, Pad, Cloud) = Setup("Löschung kommt verzögert an")
    let Id = Phone.AddBook("Weg"); await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    Pad.Delete(Id); await Pad.Sync(Cloud)
    await Phone.Sync(SlowFolder(Inner: Cloud, Hidden: { $0.hasPrefix("Deleted") ? nil : true }))
    Check(Phone.Titles == ["Weg"], "Ohne Merker wird nichts gelöscht")
    await Pad.Sync(Cloud)
    Check(Pad.Titles.isEmpty, "Und nichts wiederbelebt")
    await Phone.Sync(Cloud)
    Check(Phone.Titles.isEmpty, "Mit Merker verschwindet es")
}
do {
    let (Phone, Pad, Cloud) = Setup("Fotos sind noch nicht geladen")
    let Id = Phone.AddBook("Groß"); Phone.AddPhoto(Id, "eins"); await Phone.Sync(Cloud)
    let Pending = await Pad.Sync(SlowFolder(Inner: Cloud, Hidden: { $0.hasSuffix(".jpg") ? false : true }))
    Check(Pad.Books.isEmpty && Pending.Waiting == 1, "Buch wartet auf nicht geladene Fotos")
    let Unknown = await Pad.Sync(SlowFolder(Inner: Cloud, Hidden: { $0.hasSuffix(".jpg") ? nil : true }))
    Check(Pad.Books.isEmpty && Unknown.Waiting == 1, "Buch wartet auf noch unbekannte Fotos")
    await Pad.Sync(Cloud)
    Check(Pad.Books[Id] != nil && Pad.IsComplete, "Danach vollständig")
}
do {
    let (Phone, Pad, Cloud) = Setup("Buch ist gerade geöffnet")
    let Id = Phone.AddBook("Offen"); await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    Pad.OpenId = Id; Pad.CanReplace = false
    Phone.AddPhoto(Id, "neu"); await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    Check(Pad.Books[Id]?.Pages.count == 1, "Beim Tippen wird nichts ausgetauscht")
    Pad.Rename(Id, "Offen iPad"); await Pad.Sync(Cloud)
    Check(Pad.Titles == ["Offen iPad"], "Gleichzeitige Änderung wartet bis zum Schließen")
    Pad.OpenId = nil; Pad.CanReplace = true; await Pad.Sync(Cloud)
    Check(Pad.Titles == ["Offen", "Offen iPad (Kopie)"] && Pad.IsComplete, "Danach sind beide Fassungen da")
}
do {
    let (Phone, Pad, Cloud) = Setup("Abgleich wird auf zwei Geräten mit vorhandenen Büchern eingeschaltet")
    _ = Phone.AddBook("A"); _ = Pad.AddBook("B")
    await Phone.Sync(Cloud); await Pad.Sync(Cloud); await Phone.Sync(Cloud)
    Check(Phone.Titles == ["A", "B"] && Pad.Titles == ["A", "B"], "Alle Bücher auf beiden Geräten")
    Phone.Records.Reset(); await Phone.Sync(Cloud)
    Check(Phone.Titles == ["A", "B"], "Verlorene Merker erzeugen keine Kopien")
}
do {
    let (Phone, Pad, Cloud) = Setup("Foto fehlt in iCloud")
    let Id = Phone.AddBook("Lücke"); Phone.AddPhoto(Id, "eins"); await Phone.Sync(Cloud)
    let Photo = try! Cloud.List().keys.first { $0.hasSuffix(".jpg") }!
    try! Cloud.Remove(Photo)
    await Phone.Sync(Cloud); await Pad.Sync(Cloud)
    Check(Pad.Books[Id] != nil && Pad.IsComplete, "Wird nachgeliefert")
}
try? FileManager.default.removeItem(at: Base)
print(Failures == 0 ? "Alle Prüfungen bestanden" : "\(Failures) Prüfungen fehlgeschlagen")
exit(Failures == 0 ? 0 : 1)
