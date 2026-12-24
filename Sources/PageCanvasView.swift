import SwiftUI

/// Mitte: die gewählte Seite in Originalproportionen, Text direkt bearbeitbar
struct PageCanvasView: View {
    @ObservedObject var Model: EditorModel
    @State private var KeyboardTop: CGFloat = .infinity
    @State private var IsDropTarget = false

    private let Padding: CGFloat = 20

    var body: some View {
        GeometryReader { Proxy in
            let Scale = max(0.1, min((Proxy.size.width - 2 * Padding) / PageLayout.Size.width,
                                     (Proxy.size.height - 2 * Padding) / PageLayout.Size.height))
            let PageHeight = PageLayout.Size.height * Scale
            let PageBottom = Proxy.frame(in: .global).minY + (Proxy.size.height + PageHeight) / 2
            // Bei eingeblendeter Tastatur rutscht die Seite so weit hoch, dass das Textfeld sichtbar bleibt
            let Shift = max(0, PageBottom + 8 - KeyboardTop)
            PageView(Scale)
                .frame(width: PageLayout.Size.width * Scale, height: PageHeight)
                .position(x: Proxy.size.width / 2, y: Proxy.size.height / 2 - Shift)
        }
        .clipped()
        .background {
            Color(.systemGray5)
                .ignoresSafeArea(edges: .bottom)
                .onTapGesture { EndEditing() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { Note in
            guard let Frame = Note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            // Schwebende (kleine) Tastaturen verdecken die Seite kaum und werden ignoriert
            let IsDocked = Frame.width >= UIScreen.main.bounds.width - 1
            withAnimation(.easeOut(duration: 0.25)) { KeyboardTop = IsDocked ? Frame.minY : .infinity }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.25)) { KeyboardTop = .infinity }
        }
    }

    private func PageView(_ Scale: CGFloat) -> some View {
        let Page = Model.SelectedPage
        let TextArea = PageLayout.TextRect(Page)
        let Fitted = PageLayout.FittedText(Page)
        return ZStack(alignment: .topLeading) {
            Color.white
                .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                .onTapGesture { EndEditing() }

            PhotoArea(Page, Scale)
                .Place(PageLayout.PhotoRect(Page), Scale)

            if !Page.IsTitle, let Info = Page.Photo?.InfoText, !Info.isEmpty {
                Text(Info)
                    .font(Font(PageLayout.BodyFont(PageLayout.InfoPointSize(Info) * Scale) as CTFont))
                    .foregroundStyle(Color(PageLayout.InfoColor))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .Place(PageLayout.InfoRect(Page), Scale)
                    .accessibilityIdentifier("InfoLine")
            }

            ZStack(alignment: Page.IsTitle ? .top : .topLeading) {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Color.gray.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .padding(-5)
                if Page.Content.isEmpty {
                    Text(Page.IsTitle ? "Titel eingeben" : "Kommentar eingeben")
                        .font(Font(PageLayout.TextFont(Page, Fitted.PointSize * Scale) as CTFont))
                        .foregroundStyle(Color.gray.opacity(0.6))
                        .allowsHitTesting(false)
                }
                PageTextView(Content: Page.Content,
                             TextFont: PageLayout.TextFont(Page, Fitted.PointSize * Scale),
                             Centered: Page.IsTitle) { Model.SetContent($0, PageId: Page.id) }
            }
            .id(Page.id)
            .Place(TextArea, Scale)

            if !Fitted.Fits {
                Label("Der Text ist zu lang für die Seite und wird im PDF gekürzt.", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.orange, in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .Place(CGRect(x: 0, y: TextArea.minY - 40, width: PageLayout.Size.width, height: 30), Scale)
            }
        }
        .overlay {
            if IsDropTarget { Rectangle().strokeBorder(Color.accentColor, lineWidth: 4) }
        }
        .environment(\.colorScheme, .light)
        .onDrop(of: [AssetDrag.ContentType, .image], isTargeted: $IsDropTarget) { Model.HandleDrop($0, PageId: Page.id) }
    }

    @ViewBuilder
    private func PhotoArea(_ Page: BookPage, _ Scale: CGFloat) -> some View {
        let IsLoading = Model.LoadingPages.contains(Page.id)
        ZStack {
            if let Photo = Page.Photo {
                PagePhotoView(Url: BookStore.PhotoUrl(Model.Current.id, Photo.FileName))
                    .contextMenu {
                        Button("Foto entfernen", systemImage: "trash", role: .destructive) { Model.RemovePhoto(Page.id) }
                    }
                    .accessibilityIdentifier("PagePhoto")
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(white: 0.96))
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.gray.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                if !IsLoading {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.badge.plus").font(.system(size: 40))
                        Text("Foto von rechts hierher ziehen oder rechts antippen")
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.gray)
                    .padding()
                }
            }
            if IsLoading {
                ProgressView()
                    .controlSize(.large)
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }
}

private extension View {
    /// Setzt ein Element an seine Stelle auf der Seite (Angaben in PDF-Punkten)
    func Place(_ Rect: CGRect, _ Scale: CGFloat) -> some View {
        frame(width: Rect.width * Scale, height: Rect.height * Scale)
            .offset(x: Rect.minX * Scale, y: Rect.minY * Scale)
    }
}

private struct PagePhotoView: View {
    let Url: URL
    @State private var Picture: UIImage?
    @State private var Failed = false

    var body: some View {
        ZStack {
            Color(white: 0.93)
            if let Picture {
                Image(uiImage: Picture).resizable()
            } else if Failed {
                Label("Foto fehlt", systemImage: "exclamationmark.triangle").foregroundStyle(.gray)
            }
        }
        .task(id: Url) {
            let Url = Url
            let Result = await Task.detached(priority: .userInitiated) {
                PageRenderer.LoadImage(Url, MaxPixel: 2000)
            }.value
            if Task.isCancelled { return }
            Picture = Result
            Failed = Result == nil
        }
    }
}

/// Textfeld ohne Innenabstand, damit der Umbruch genau dem PDF entspricht
private struct PageTextView: UIViewRepresentable {
    let Content: String
    let TextFont: UIFont
    let Centered: Bool
    let OnChange: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(OnChange) }

    func makeUIView(context: Context) -> UITextView {
        let Field = UITextView()
        Field.delegate = context.coordinator
        Field.backgroundColor = .clear
        Field.textColor = PageLayout.TextColor
        Field.textAlignment = Centered ? .center : .left
        Field.textContainerInset = .zero
        Field.textContainer.lineFragmentPadding = 0
        Field.adjustsFontForContentSizeCategory = false
        Field.accessibilityIdentifier = "PageText"
        // Fotos sollen auch über dem Textfeld auf die Seite fallen
        for Interaction in Field.interactions where Interaction is UIDropInteraction {
            Field.removeInteraction(Interaction)
        }
        return Field
    }

    func updateUIView(_ Field: UITextView, context: Context) {
        context.coordinator.OnChange = OnChange
        if Field.font != TextFont { Field.font = TextFont }
        // Während einer Eingabe mit Vorschlägen (markedText) nicht eingreifen
        if Field.text != Content && Field.markedTextRange == nil { Field.text = Content }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var OnChange: (String) -> Void
        init(_ OnChange: @escaping (String) -> Void) { self.OnChange = OnChange }
        func textViewDidChange(_ textView: UITextView) { OnChange(textView.text) }
    }
}
