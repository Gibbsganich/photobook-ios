import SwiftUI

/// Ordner der App in iCloud. Zugriffe laufen über den NSFileCoordinator, damit sie sich nicht mit iCloud überschneiden.
final class CloudFolder: RemoteFolder, @unchecked Sendable {
    private let Root: URL
    private let Lock = NSLock()
    private var Known: [String: Bool] = [:]

    init(Root: URL) { self.Root = Root }

    private func Target(_ Path: String) -> URL { Root.appendingPathComponent(Path) }

    /// Übernimmt das Ergebnis der iCloud-Suche; sie kennt auch Dateien, die hier noch nicht geladen sind
    func Update(_ Items: [NSMetadataItem]) {
        let Marker = Root.lastPathComponent + "/"
        var Found: [String: Bool] = [:]
        for Item in Items {
            guard let Place = Item.value(forAttribute: NSMetadataItemURLKey) as? URL,
                  let Range = Place.path.range(of: Marker) else { continue }
            let Status = Item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
            Found[String(Place.path[Range.upperBound...])] = Status == NSMetadataUbiquitousItemDownloadingStatusCurrent
        }
        Lock.withLock { Known = Found }
    }

    func List() throws -> [String: Bool] {
        // Was laut Suche geladen ist, hier aber fehlt, wurde gerade gelöscht
        var Found = Lock.withLock { Known }.filter { !$0.value || FileManager.default.fileExists(atPath: Target($0.key).path) }
        // Eben erst geschriebene Dateien kennt die Suche noch nicht
        for case let Path as String in FileManager.default.enumerator(atPath: Root.path) ?? FileManager.DirectoryEnumerator() {
            guard Found[Path] == nil, Path.hasPrefix("Books/") || Path.hasPrefix("Deleted/"), !Path.hasSuffix(".icloud") else { continue }
            let Values = try? Target(Path).resourceValues(forKeys: [.isDirectoryKey, .ubiquitousItemDownloadingStatusKey])
            if Values?.isDirectory == true { continue }
            Found[Path] = Values?.ubiquitousItemDownloadingStatus.map { $0 == .current } ?? true
        }
        return Found.filter { $0.key.hasPrefix("Books/") || $0.key.hasPrefix("Deleted/") }
    }

    func RequestDownload(_ Path: String) {
        try? FileManager.default.startDownloadingUbiquitousItem(at: Target(Path))
    }

    private func Coordinate(Reading Place: URL, _ Work: (URL) throws -> Void) throws {
        var Blocked: NSError?
        var Failure: Error?
        NSFileCoordinator().coordinate(readingItemAt: Place, options: .withoutChanges, error: &Blocked) { Actual in
            do { try Work(Actual) } catch { Failure = error }
        }
        if let Problem = Blocked ?? Failure { throw Problem }
    }

    private func Coordinate(Writing Place: URL, _ Options: NSFileCoordinator.WritingOptions, _ Work: (URL) throws -> Void) throws {
        var Blocked: NSError?
        var Failure: Error?
        NSFileCoordinator().coordinate(writingItemAt: Place, options: Options, error: &Blocked) { Actual in
            do { try Work(Actual) } catch { Failure = error }
        }
        if let Problem = Blocked ?? Failure { throw Problem }
    }

    func Read(_ Path: String) throws -> Data {
        var Raw = Data()
        try Coordinate(Reading: Target(Path)) { Raw = try Data(contentsOf: $0) }
        return Raw
    }

    private func MakeParent(_ File: URL) throws {
        try FileManager.default.createDirectory(at: File.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    func Write(_ Raw: Data, _ Path: String) throws {
        try MakeParent(Target(Path))
        try Coordinate(Writing: Target(Path), .forReplacing) { try Raw.write(to: $0, options: .atomic) }
    }

    func Upload(_ Source: URL, _ Path: String) throws {
        try MakeParent(Target(Path))
        try Coordinate(Writing: Target(Path), .forReplacing) { Actual in
            if !FileManager.default.fileExists(atPath: Actual.path) { try FileManager.default.copyItem(at: Source, to: Actual) }
        }
    }

    func Download(_ Path: String, _ Destination: URL) throws {
        try Coordinate(Reading: Target(Path)) { try FileManager.default.copyItem(at: $0, to: Destination) }
    }

    func Remove(_ Path: String) throws {
        try Coordinate(Writing: Target(Path), .forDeleting) { try FileManager.default.removeItem(at: $0) }
    }
}

/// Stößt den Abgleich an und zeigt seinen Zustand
@MainActor
final class CloudSync: ObservableObject {
    enum Condition: Equatable {
        case Off, Unavailable, Working, Loading(Int), Done(Date), Failed(String)
    }

    @Published private(set) var Status = Condition.Off
    @Published var IsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(IsEnabled, forKey: "CloudSync")
            Restart()
        }
    }

    private let Store: BookStore
    private var Engine: SyncEngine?
    private var Folder: CloudFolder?
    private var Query: NSMetadataQuery?
    private var Observers: [NSObjectProtocol] = []
    private var StartTask: Task<Void, Never>?
    private var ScheduleTask: Task<Void, Never>?
    private var IsRunning = false
    private var NeedsRun = false
    private var BackgroundTicket = UIBackgroundTaskIdentifier.invalid

    init(_ Store: BookStore) {
        self.Store = Store
        IsEnabled = UserDefaults.standard.object(forKey: "CloudSync") as? Bool ?? true
        Store.OnChange = { [weak self] in self?.Schedule() }
        NotificationCenter.default.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.Restart() }
        }
        Restart()
    }

    var StatusText: String {
        switch Status {
        case .Off: return "Abgleich ist ausgeschaltet"
        case .Unavailable: return "iCloud nicht verfügbar. Bitte in den Einstellungen bei iCloud anmelden und iCloud Drive einschalten."
        case .Working: return "Wird abgeglichen …"
        case .Loading(let Count): return Count == 1 ? "1 Fotobuch wird geladen …" : "\(Count) Fotobücher werden geladen …"
        case .Done(let Moment): return "Abgeglichen um \(Moment.formatted(.dateTime.hour().minute().locale(Locale(identifier: "de_DE")))) Uhr"
        case .Failed(let Message): return "Abgleich fehlgeschlagen: \(Message)"
        }
    }

    var Symbol: String {
        switch Status {
        case .Off: return "icloud.slash"
        case .Unavailable, .Failed: return "exclamationmark.icloud"
        case .Working, .Loading: return "arrow.triangle.2.circlepath.icloud"
        case .Done: return "checkmark.icloud"
        }
    }

    // MARK: Start

    func Restart() {
        StartTask?.cancel()
        ScheduleTask?.cancel()
        Query?.stop()
        Query = nil
        Observers.forEach(NotificationCenter.default.removeObserver)
        Observers = []
        Engine = nil
        Folder = nil
        guard IsEnabled else {
            Status = .Off
            return
        }

        #if targetEnvironment(simulator)
        // Automatischer Test: ein gewöhnlicher Ordner ersetzt iCloud
        if let Path = UserDefaults.standard.string(forKey: "SyncFolder") {
            Engine = MakeEngine(PlainFolder(Root: URL(fileURLWithPath: Path)))
            Schedule()
            return
        }
        #endif

        guard let Token = FileManager.default.ubiquityIdentityToken else {
            Status = .Unavailable
            return
        }
        CheckAccount(Token)
        Status = .Working
        StartTask = Task {
            // Kann beim ersten Mal dauern, daher nicht im Vordergrund
            let Root = await Task.detached { FileManager.default.url(forUbiquityContainerIdentifier: nil) }.value
            if Task.isCancelled { return }
            guard let Root else {
                Status = .Unavailable
                return
            }
            StartQuery(Root)
        }
    }

    private func MakeEngine(_ Remote: RemoteFolder) -> SyncEngine {
        SyncEngine(Remote: Remote, LocalFolder: BookStore.RootFolder, Records: BookStore.Records, Library: Store)
    }

    private func CheckAccount(_ Token: any NSCoding & NSCopying & NSObjectProtocol) {
        let Key = "CloudAccount"
        var Previous: NSObjectProtocol?
        if let Raw = UserDefaults.standard.data(forKey: Key), let Reader = try? NSKeyedUnarchiver(forReadingFrom: Raw) {
            Reader.requiresSecureCoding = false
            Previous = Reader.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? NSObjectProtocol
        }
        if let Previous, !Previous.isEqual(Token) { BookStore.Records.Reset() }
        if let Raw = try? NSKeyedArchiver.archivedData(withRootObject: Token, requiringSecureCoding: false) {
            UserDefaults.standard.set(Raw, forKey: Key)
        }
    }

    private func StartQuery(_ Root: URL) {
        let Cloud = CloudFolder(Root: Root)
        let Search = NSMetadataQuery()
        Search.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        Search.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
        Folder = Cloud
        Query = Search
        for Name in [NSNotification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            Observers.append(NotificationCenter.default.addObserver(forName: Name, object: Search, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.TakeResults() }
            })
        }
        Search.start()
    }

    private func TakeResults() {
        guard let Query, let Folder else { return }
        Query.disableUpdates()
        Folder.Update(Query.results.compactMap { $0 as? NSMetadataItem })
        Query.enableUpdates()
        // Erst wenn iCloud alle Dateien genannt hat, darf abgeglichen werden
        if Engine == nil { Engine = MakeEngine(Folder) }
        Schedule()
    }

    // MARK: Abgleich

    func Schedule(After Delay: Double = 1) {
        ScheduleTask?.cancel()
        ScheduleTask = Task {
            try? await Task.sleep(for: .seconds(Delay))
            if !Task.isCancelled { await Run() }
        }
    }

    /// Beim Verlassen der App: angefangene Änderungen noch an iCloud übergeben
    func RunBeforeSuspension() {
        guard Engine != nil, BackgroundTicket == .invalid else { return }
        BackgroundTicket = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.EndBackground() }
        }
        Task {
            await Run()
            EndBackground()
        }
    }

    private func EndBackground() {
        guard BackgroundTicket != .invalid else { return }
        UIApplication.shared.endBackgroundTask(BackgroundTicket)
        BackgroundTicket = .invalid
    }

    func Run() async {
        guard let Engine else { return }
        if IsRunning {
            NeedsRun = true
            return
        }
        IsRunning = true
        if case .Done = Status {} else { Status = .Working }
        let Outcome = await Engine.Run()
        IsRunning = false
        guard self.Engine === Engine else {
            Schedule()
            return
        }
        if let Message = Outcome.ErrorText {
            Status = .Failed(Message)
            Schedule(After: 30)
        } else if Outcome.Waiting > 0 {
            Status = .Loading(Outcome.Waiting)
            Schedule(After: 5)
        } else {
            Status = .Done(Date())
        }
        if NeedsRun {
            NeedsRun = false
            Schedule()
        }
    }
}

/// Wolkensymbol auf der Startseite: Zustand und Schalter
struct CloudMenu: View {
    @ObservedObject var Sync: CloudSync

    var body: some View {
        Menu {
            Section(Sync.StatusText) {
                Toggle("Über iCloud abgleichen", isOn: $Sync.IsEnabled)
                if Sync.IsEnabled {
                    Button("Jetzt abgleichen", systemImage: "arrow.clockwise") {
                        if Sync.Status == .Unavailable { Sync.Restart() } else { Sync.Schedule(After: 0) }
                    }
                }
            }
        } label: {
            Label("iCloud", systemImage: Sync.Symbol)
        }
        .accessibilityIdentifier("CloudMenu")
        .accessibilityValue(Sync.StatusText)
    }
}
