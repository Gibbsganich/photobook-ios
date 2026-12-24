import SwiftUI
import Photos
import UniformTypeIdentifiers

/// Ein aus der Fotoleiste gezogenes Foto wird nur mit seiner Kennung übergeben
enum AssetDrag {
    static let ContentType = UTType(exportedAs: "com.gibbsganich.photobook.asset")

    static func Provider(_ AssetId: String) -> NSItemProvider {
        let Provider = NSItemProvider()
        Provider.registerDataRepresentation(forTypeIdentifier: ContentType.identifier, visibility: .ownProcess) { Completion in
            Completion(Data(AssetId.utf8), nil)
            return nil
        }
        return Provider
    }
}

/// Leiste rechts: Fotos aus der Mediathek
struct PhotoSidebarView: View {
    @ObservedObject var Library: PhotoLibrary
    let UsedAssets: Set<String>
    let OnTap: (String) -> Void
    @Environment(\.openURL) private var OpenUrl

    private let Columns = [GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3)]

    var body: some View {
        VStack(spacing: 0) {
            if Library.HasAccess {
                AlbumMenu
                if Library.Status == .limited {
                    Button("Weitere Fotos freigeben") { Library.ChooseMorePhotos() }
                        .font(.footnote)
                        .padding(.bottom, 8)
                }
                Divider()
                if Library.Assets.count == 0 {
                    ContentUnavailableView("Keine Fotos", systemImage: "photo.on.rectangle")
                } else {
                    Grid
                }
            } else if Library.Status != .notDetermined {
                ContentUnavailableView {
                    Label("Kein Zugriff auf Fotos", systemImage: "lock")
                } description: {
                    Text("Bitte in den iPad-Einstellungen den Zugriff auf Fotos erlauben.")
                } actions: {
                    Button("Einstellungen öffnen") {
                        if let Target = URL(string: UIApplication.openSettingsURLString) { OpenUrl(Target) }
                    }
                }
            } else {
                Spacer()
            }
        }
        .background(Color(.systemBackground))
    }

    private var AlbumMenu: some View {
        Menu {
            Picker("Album", selection: $Library.SelectedAlbum) {
                ForEach(Library.Albums) { Album in Text(Album.Title).tag(Album) }
            }
        } label: {
            HStack(spacing: 5) {
                Text(Library.SelectedAlbum.Title).font(.headline).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("AlbumMenu")
    }

    private var Grid: some View {
        ScrollView {
            LazyVGrid(columns: Columns, spacing: 3) {
                ForEach(0..<Library.Assets.count, id: \.self) { Index in
                    // Nach Änderungen der Mediathek kann ein alter Index kurzzeitig zu groß sein
                    if Index < Library.Assets.count {
                        let Asset = Library.Assets.object(at: Index)
                        PhotoCell(Library: Library, Asset: Asset, IsUsed: UsedAssets.contains(Asset.localIdentifier))
                            .onTapGesture { OnTap(Asset.localIdentifier) }
                            .onDrag { AssetDrag.Provider(Asset.localIdentifier) }
                            .accessibilityElement()
                            .accessibilityLabel("Foto \(Index + 1)")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityIdentifier("Photo\(Index)")
                    }
                }
            }
            .padding(3)
        }
        .id(Library.SelectedAlbum)
    }
}

private struct PhotoCell: View {
    let Library: PhotoLibrary
    let Asset: PHAsset
    let IsUsed: Bool
    @State private var Picture: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let Picture {
                    Image(uiImage: Picture).resizable().scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                if IsUsed {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .padding(5)
                }
            }
            .contentShape(Rectangle())
            .task(id: Asset.localIdentifier) {
                for await Next in Library.Thumbnails(Asset, Side: 300) { Picture = Next }
            }
    }
}
