import SwiftUI
import Photos
import PhotosUI

struct PhotoAlbum: Identifiable, Hashable {
    /// Leer = alle Fotos
    let id: String
    let Title: String
}

/// Zugriff auf die Fotomediathek für die Leiste rechts
@MainActor
final class PhotoLibrary: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    static let AllPhotos = PhotoAlbum(id: "", Title: "Alle Fotos")

    @Published private(set) var Status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var Assets = PHFetchResult<PHAsset>()
    @Published private(set) var Albums: [PhotoAlbum] = [AllPhotos]
    @Published var SelectedAlbum = AllPhotos {
        didSet { if oldValue != SelectedAlbum { LoadAssets() } }
    }

    private let Manager = PHCachingImageManager()
    private var IsObserving = false

    var HasAccess: Bool { Status == .authorized || Status == .limited }

    func Start() async {
        if Status == .notDetermined {
            Status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        } else {
            Status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        }
        guard HasAccess else { return }
        if !IsObserving {
            IsObserving = true
            PHPhotoLibrary.shared().register(self)
        }
        LoadAlbums()
        LoadAssets()
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            LoadAlbums()
            LoadAssets()
        }
    }

    private func LoadAlbums() {
        var Result = [Self.AllPhotos]
        let Smart: [PHAssetCollectionSubtype] = [.smartAlbumFavorites, .smartAlbumPanoramas, .smartAlbumScreenshots]
        for Subtype in Smart {
            Result += NonEmpty(PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: Subtype, options: nil))
        }
        let Sorting = PHFetchOptions()
        Sorting.sortDescriptors = [NSSortDescriptor(key: "localizedTitle", ascending: true)]
        Result += NonEmpty(PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: Sorting))
        Albums = Result
        if !Result.contains(SelectedAlbum) { SelectedAlbum = Self.AllPhotos }
    }

    private func NonEmpty(_ Collections: PHFetchResult<PHAssetCollection>) -> [PhotoAlbum] {
        (0..<Collections.count).compactMap { Index in
            let Collection = Collections.object(at: Index)
            let HasImages = PHAsset.fetchAssets(in: Collection, options: Self.ImageOptions(Limit: 1)).count > 0
            guard HasImages, let Title = Collection.localizedTitle else { return nil }
            return PhotoAlbum(id: Collection.localIdentifier, Title: Title)
        }
    }

    nonisolated private static func ImageOptions(Limit: Int = 0) -> PHFetchOptions {
        let Options = PHFetchOptions()
        Options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        Options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        Options.fetchLimit = Limit
        return Options
    }

    private func LoadAssets() {
        if SelectedAlbum.id.isEmpty {
            Assets = PHAsset.fetchAssets(with: Self.ImageOptions())
        } else if let Collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [SelectedAlbum.id], options: nil).firstObject {
            Assets = PHAsset.fetchAssets(in: Collection, options: Self.ImageOptions())
        } else {
            Assets = PHFetchResult<PHAsset>()
        }
    }

    /// Liefert erst eine grobe, dann die scharfe Miniatur
    func Thumbnails(_ Asset: PHAsset, Side: CGFloat) -> AsyncStream<UIImage> {
        let Options = PHImageRequestOptions()
        Options.deliveryMode = .opportunistic
        Options.isNetworkAccessAllowed = true
        let Manager = Manager
        return AsyncStream { Stream in
            let Request = Manager.requestImage(
                for: Asset, targetSize: CGSize(width: Side, height: Side), contentMode: .aspectFill, options: Options
            ) { Picture, Info in
                if let Picture { Stream.yield(Picture) }
                if (Info?[PHImageResultIsDegradedKey] as? Bool) != true { Stream.finish() }
            }
            Stream.onTermination = { _ in Manager.cancelImageRequest(Request) }
        }
    }

    func ChooseMorePhotos() {
        let Scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard var Top = Scene?.keyWindow?.rootViewController else { return }
        while let Next = Top.presentedViewController { Top = Next }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: Top)
    }
}
