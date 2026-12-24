import SwiftUI

/// Miniatur einer Seite; wird bei Änderungen kurz verzögert neu gezeichnet
struct ThumbnailView: View {
    let Page: BookPage
    let BookId: UUID
    let Width: CGFloat
    @State private var Picture: UIImage?

    var body: some View {
        ZStack {
            Color.white
            if let Picture { Image(uiImage: Picture).resizable() }
        }
        .frame(width: Width, height: Width * PageLayout.Size.height / PageLayout.Size.width)
        .overlay(Rectangle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
        .task(id: Page) {
            if Picture != nil {
                try? await Task.sleep(for: .seconds(0.25))
                if Task.isCancelled { return }
            }
            let (Page, BookId, Width) = (Page, BookId, Width)
            let Result = await Task.detached(priority: .utility) {
                PageRenderer.Thumbnail(Page, BookId: BookId, Width: Width)
            }.value
            if !Task.isCancelled { Picture = Result }
        }
    }
}
