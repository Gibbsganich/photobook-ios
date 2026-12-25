import SwiftUI
import UniformTypeIdentifiers

/// Zustand des gerade bearbeiteten Fotobuchs; Änderungen werden automatisch gespeichert
@MainActor
final class EditorModel: ObservableObject {
    @Published private(set) var Current: Book
    @Published private(set) var SelectedId: UUID
    @Published private(set) var LoadingPages: Set<UUID> = []
    @Published var ErrorText: String?

    private let Store: BookStore
    private var SaveTask: Task<Void, Never>?
    private var PlaceTask: Task<Void, Never>?
    private var HasChanges = false
    /// Je Seite zählt nur das zuletzt abgelegte Foto
    private var ImportTokens: [UUID: UUID] = [:]

    init(_ Item: Book, Store: BookStore) {
        Current = Item
        SelectedId = Item.Pages[0].id
        self.Store = Store
    }

    var SelectedIndex: Int { Current.Pages.firstIndex { $0.id == SelectedId } ?? 0 }
    var SelectedPage: BookPage { Current.Pages[SelectedIndex] }
    var UsedAssets: Set<String> { Set(Current.Pages.compactMap { $0.Photo?.AssetId }) }

    func Select(_ PageId: UUID) { SelectedId = PageId }

    // MARK: Seiten

    /// Fügt eine leere Seite nach der gewählten ein
    @discardableResult
    func AddPage() -> UUID {
        let Page = BookPage()
        Current.Pages.insert(Page, at: SelectedIndex + 1)
        SelectedId = Page.id
        MarkChanged()
        return Page.id
    }

    func DeletePage(_ PageId: UUID) {
        guard let Index = Current.Pages.firstIndex(where: { $0.id == PageId }), Index > 0 else { return }
        Current.Pages.remove(at: Index)
        if SelectedId == PageId {
            SelectedId = Current.Pages[min(Index, Current.Pages.count - 1)].id
        }
        MarkChanged()
    }

    /// Verschieben in der Liste; die Titelseite ist darin nicht enthalten
    func MovePages(_ From: IndexSet, _ To: Int) {
        var Inner = Array(Current.Pages.dropFirst())
        Inner.move(fromOffsets: From, toOffset: To)
        Current.Pages = [Current.Pages[0]] + Inner
        MarkChanged()
    }

    func CanMoveSelected(_ Step: Int) -> Bool {
        SelectedIndex > 0 && (1..<Current.Pages.count).contains(SelectedIndex + Step)
    }

    func MoveSelected(_ Step: Int) {
        guard CanMoveSelected(Step) else { return }
        Current.Pages.swapAt(SelectedIndex, SelectedIndex + Step)
        MarkChanged()
    }

    func SetContent(_ Value: String, PageId: UUID) {
        guard let Index = Current.Pages.firstIndex(where: { $0.id == PageId }), Current.Pages[Index].Content != Value else { return }
        Current.Pages[Index].Content = Value
        MarkChanged()
    }

    func RemovePhoto(_ PageId: UUID) {
        guard let Index = Current.Pages.firstIndex(where: { $0.id == PageId }) else { return }
        ImportTokens[PageId] = nil
        Current.Pages[Index].Photo = nil
        MarkChanged()
    }

    // MARK: Fotos

    /// Antippen: leere Seite füllen, sonst neue Seite mit dem Foto anlegen
    func UsePhoto(_ AssetId: String) {
        let Page = SelectedPage
        let IsFree = Page.Photo == nil && !LoadingPages.contains(Page.id)
        let Target = IsFree ? Page.id : AddPage()
        ImportAsset(AssetId, PageId: Target)
    }

    func ImportAsset(_ AssetId: String, PageId: UUID) {
        let (BookId, MaxPixel) = (Current.id, Current.Format.MaxPixel)
        RunImport(PageId) { try await PhotoImporter.Import(AssetId: AssetId, BookId: BookId, MaxPixel: MaxPixel) }
    }

    /// Abgelegtes Foto übernehmen. Ohne PageId wird eine neue Seite angelegt.
    func HandleDrop(_ Providers: [NSItemProvider], PageId: UUID?) -> Bool {
        let (BookId, MaxPixel) = (Current.id, Current.Format.MaxPixel)
        let AssetType = AssetDrag.ContentType.identifier
        if let Provider = Providers.first(where: { $0.hasItemConformingToTypeIdentifier(AssetType) }) {
            let Target = PageId ?? AddPage()
            RunImport(Target) {
                let Raw = try await Self.LoadData(Provider, AssetType)
                return try await PhotoImporter.Import(AssetId: String(decoding: Raw, as: UTF8.self), BookId: BookId, MaxPixel: MaxPixel)
            }
            return true
        }
        let ImageType = UTType.image.identifier
        if let Provider = Providers.first(where: { $0.hasItemConformingToTypeIdentifier(ImageType) }) {
            let Target = PageId ?? AddPage()
            RunImport(Target) {
                let Raw = try await Self.LoadData(Provider, ImageType)
                return try await PhotoImporter.Import(Raw: Raw, BookId: BookId, MaxPixel: MaxPixel)
            }
            return true
        }
        return false
    }

    private static func LoadData(_ Provider: NSItemProvider, _ TypeId: String) async throws -> Data {
        try await withCheckedThrowingContinuation { Continuation in
            _ = Provider.loadDataRepresentation(forTypeIdentifier: TypeId) { Raw, Failure in
                if let Raw {
                    Continuation.resume(returning: Raw)
                } else {
                    Continuation.resume(throwing: Failure ?? PhotoImportError(Message: "Das Foto konnte nicht übernommen werden."))
                }
            }
        }
    }

    private func RunImport(_ PageId: UUID, _ Work: @escaping () async throws -> PagePhoto) {
        let Token = UUID()
        ImportTokens[PageId] = Token
        LoadingPages.insert(PageId)
        Task {
            var Loaded: PagePhoto?
            var Failure: Error?
            do { Loaded = try await Work() } catch { Failure = error }
            // Inzwischen durch ein anderes Foto ersetzt oder entfernt
            guard ImportTokens[PageId] == Token else {
                if ImportTokens[PageId] == nil { LoadingPages.remove(PageId) }
                return
            }
            ImportTokens[PageId] = nil
            LoadingPages.remove(PageId)
            if let Failure {
                ErrorText = Failure.localizedDescription
            } else if let Loaded, let Index = Current.Pages.firstIndex(where: { $0.id == PageId }) {
                Current.Pages[Index].Photo = Loaded
                MarkChanged()
                FindPlaces()
            }
        }
    }

    /// Ermittelt fehlende Ortsnamen nacheinander (auch für Fotos, bei denen früher kein Internet da war)
    func FindPlaces() {
        guard PlaceTask == nil else { return }
        PlaceTask = Task {
            var Tried: Set<String> = []
            while let Photo = Current.Pages.compactMap(\.Photo).first(where: { $0.NeedsPlace && !Tried.contains($0.FileName) }),
                  let Latitude = Photo.Latitude, let Longitude = Photo.Longitude {
                Tried.insert(Photo.FileName)
                guard let Place = await PlaceFinder.Find(Latitude: Latitude, Longitude: Longitude) else { continue }
                if let Index = Current.Pages.firstIndex(where: { $0.Photo?.FileName == Photo.FileName }) {
                    Current.Pages[Index].Photo?.Place = Place
                    MarkChanged()
                }
            }
            PlaceTask = nil
        }
    }

    // MARK: Speichern

    private func MarkChanged() {
        HasChanges = true
        SaveTask?.cancel()
        SaveTask = Task {
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { SaveNow() }
        }
    }

    func SaveNow() {
        SaveTask?.cancel()
        guard HasChanges else { return }
        Current.ModifiedAt = Date()
        if Store.Save(Current) { HasChanges = false }
    }

    func Close() {
        SaveNow()
        if !HasChanges && LoadingPages.isEmpty { Store.RemoveUnusedPhotos(Current) }
    }
}
