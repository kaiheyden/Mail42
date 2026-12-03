import AppKit
import SwiftUI

/// Welche Bilder der Betrachter zeigt und welches gerade.
struct ImageViewerState {
    let messageId: Int64
    let pictures: [(index: Int, name: String, image: NSImage)]
    var current: Int
}

/// Bilder aus einer Mail groß ansehen: dunkler Hintergrund, Zoomen (Trackpad, Doppelklick, + und −),
/// Blättern (Pfeile oder Pfeiltasten), Speichern und Schließen (Esc).
struct ImageViewer: View {
    let state: ImageViewerState
    @EnvironmentObject var app: AppModel
    @State private var scale: CGFloat = 1
    @State private var pinch: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var drag: CGSize = .zero

    private var picture: (index: Int, name: String, image: NSImage) { state.pictures[state.current] }

    var body: some View {
        ZStack {
            Color.black.opacity(0.94)
                .onTapGesture { close() }
            Image(nsImage: picture.image)
                .resizable().aspectRatio(contentMode: .fit)
                .padding(EdgeInsets(top: 64, leading: 70, bottom: 40, trailing: 70))
                .scaleEffect(scale * pinch)
                .offset(x: offset.width + drag.width, y: offset.height + drag.height)
                .gesture(MagnificationGesture()
                    .onChanged { pinch = $0 }
                    .onEnded { value in
                        scale = min(max(scale * value, 1), 6)
                        pinch = 1
                        if scale == 1 { offset = .zero }
                    })
                .simultaneousGesture(DragGesture()
                    .onChanged { if scale > 1 { drag = $0.translation } }
                    .onEnded { value in
                        if scale > 1 {
                            offset.width += value.translation.width
                            offset.height += value.translation.height
                        }
                        drag = .zero
                    })
                .onTapGesture(count: 2) { zoom(to: scale > 1 ? 1 : 2.5) }
                .id(state.current)

            VStack {
                HStack(spacing: 6) {
                    Text(picture.name).font(Fonts.ui(13, .semibold)).foregroundColor(.white.opacity(0.85)).lineLimit(1)
                    if state.pictures.count > 1 {
                        Text("\(state.current + 1) von \(state.pictures.count)").font(Fonts.ui(12)).foregroundColor(.white.opacity(0.5))
                    }
                    Spacer()
                    tool("minus.magnifyingglass", "Kleiner (−)") { zoom(to: max(scale / 1.5, 1)) }
                        .keyboardShortcut("-", modifiers: [])
                    tool("plus.magnifyingglass", "Größer (+)") { zoom(to: min(scale * 1.5, 6)) }
                        .keyboardShortcut("+", modifiers: [])
                    tool("square.and.arrow.down", "Speichern …") { save() }
                        .keyboardShortcut("s", modifiers: .command)
                    tool("xmark", "Schließen (Esc)") { close() }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(EdgeInsets(top: 14, leading: 22, bottom: 0, trailing: 14))
                Spacer()
            }
            if state.pictures.count > 1 {
                HStack {
                    tool("chevron.left", "Vorheriges Bild (←)") { step(-1) }
                        .keyboardShortcut(.leftArrow, modifiers: [])
                    Spacer()
                    tool("chevron.right", "Nächstes Bild (→)") { step(1) }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                }
                .padding(.horizontal, 14)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private func tool(_ icon: String, _ tip: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundColor(.white.opacity(0.85))
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tip)
    }

    private func zoom(to value: CGFloat) {
        withAnimation(.easeOut(duration: 0.18)) {
            scale = value
            if value == 1 { offset = .zero }
        }
    }

    private func step(_ delta: Int) {
        guard var next = app.imageViewer else { return }
        let n = state.pictures.count
        next.current = (state.current + delta + n) % n
        scale = 1; offset = .zero
        app.imageViewer = next
    }

    private func save() {
        let pic = picture
        Task { await ReaderModel.saveAttachment(messageId: state.messageId, index: pic.index, name: pic.name) }
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.15)) { app.imageViewer = nil }
    }
}
