import SwiftUI
import YTMCore
import YTMPlayback

/// The songs after the one playing, in the order they will play. A tap plays one, its handle moves it, and a swipe
/// towards the leading edge takes it out; every edit goes to the player's queue, which is what will be played.
struct QueueTrackList: View {
    let entries: [Queue<Track>.Entry]
    /// Where `entries`' first song sits in the player's queue, which the edits are addressed by.
    let base: Int

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: Drag?

    /// One song being moved by its handle, and how far the finger has carried it.
    private struct Drag: Equatable {
        let id: Int
        let from: Int
        var dy: CGFloat
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(entries.indices, id: \.self) { index in
                row(index)
            }
        }
    }

    private func row(_ index: Int) -> some View {
        let entry = entries[index]
        let dragging = drag?.from == index
        return QueueTrackRow(entry: entry, raised: dragging) {
            handle(index)
        }
        .frame(height: QueueLayout.row)
        // The row moves with the finger; the rows it passes stand aside, and the queue takes the new order once
        // it is let go, so nothing plays a second time and nothing jumps.
        .offset(y: dragging ? drag?.dy ?? 0 : shift(index))
        .zIndex(dragging ? 1 : 0)
        .animation(dragging || reduceMotion ? nil : .snappy(duration: 0.22), value: shift(index))
        .contentShape(Rectangle())
        .onTapGesture { app.player.jump(to: base + index) }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { app.player.jump(to: base + index) }
        .modifier(SwipeToRemove { app.player.removeQueue(entryID: entry.id) })
        .contextMenu { menu(entry, index: index) }
    }

    /// The three lines that move the song, which take the finger at once rather than after a long press.
    private func handle(_ index: Int) -> some View {
        QueueDragHandle(
            began: { drag = Drag(id: entries[index].id, from: index, dy: 0) },
            changed: { dy in
                guard let current = drag, current.from == index else { return }
                drag = Drag(id: current.id, from: index, dy: dy)
            },
            ended: { dy in
                guard let current = drag, current.from == index else { return }
                let to = target(dy, from: index)
                drag = nil
                if to != index { app.player.moveQueue(entryID: current.id, to: base + to) }
            }
        )
    }

    /// Where the song would land were it let go now, a row at a time.
    private func target(_ dy: CGFloat, from index: Int) -> Int {
        let rows = Int((dy / QueueLayout.row).rounded())
        return min(max(index + rows, 0), max(entries.count - 1, 0))
    }

    /// How far a row stands aside for the one being carried over it.
    private func shift(_ index: Int) -> CGFloat {
        guard let drag else { return 0 }
        let to = target(drag.dy, from: drag.from)
        if index == drag.from { return 0 }
        if drag.from < to, index > drag.from, index <= to { return -QueueLayout.row }
        if drag.from > to, index < drag.from, index >= to { return QueueLayout.row }
        return 0
    }

    @ViewBuilder private func menu(_ entry: Queue<Track>.Entry, index: Int) -> some View {
        Button { app.player.playNext(queueOffsets: IndexSet(integer: base + index)) } label: {
            Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward")
        }
        Button { app.player.removeQueue(entryID: entry.id) } label: {
            Label("Remove from queue", systemImage: "minus.circle")
        }
        TrackDownloadItem(track: entry.item)
        LinkItems(link: entry.item.link, title: entry.item.title)
        if let artist = entry.item.artists.first { BlockItem(artist: artist) }
        TrackLibraryMenu(track: entry.item)
    }
}

/// One song of the queue: its cover, the song over its artist, and the handle that moves it.
struct QueueTrackRow<Handle: View>: View {
    let entry: Queue<Track>.Entry
    /// Lifted off the list while it is being carried.
    var raised = false
    @ViewBuilder let handle: Handle

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: QueueLayout.artGap) {
            ArtworkView(url: entry.item.thumbnail, size: QueueLayout.art, radius: QueueLayout.artRadius)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(entry.item.title)
                        .scaledFont(QueueLayout.title)
                        .foregroundStyle(theme.text)
                    if entry.isRecommended {
                        Image(systemName: "sparkles")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                            .accessibilityHidden(true)
                    }
                }
                Text(entry.item.artistNames)
                    .scaledFont(QueueLayout.subtitle)
                    .foregroundStyle(theme.textSecondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Plays this song")
            .accessibilityValue(entry.isRecommended ? "Smart Shuffle pick" : "")
            handle
        }
        .frame(height: QueueLayout.row)
        .background {
            if raised {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(theme.ink.opacity(0.1))
                    .padding(.horizontal, -12)
            }
        }
    }
}

/// The drag a row's handle takes, reported as the finger travels and as it lets go.
struct QueueDragHandle: View {
    let began: () -> Void
    let changed: (CGFloat) -> Void
    let ended: (CGFloat) -> Void

    @Environment(\.theme) private var theme
    @State private var dragging = false

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(theme.textSecondary.opacity(0.7))
            .frame(width: QueueLayout.handleTarget, height: QueueLayout.row)
            .contentShape(Rectangle())
            .gesture(
                // The finger's own travel on the screen, as the row it holds moves with it: measured in the row's
                // space, the row would cancel its own movement and sit still.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if !dragging {
                            dragging = true
                            began()
                        }
                        changed(value.translation.height)
                    }
                    .onEnded { value in
                        dragging = false
                        ended(value.translation.height)
                    }
            )
            .accessibilityLabel("Reorder")
            .accessibilityHint("Moves the song in the queue")
    }
}

/// A swipe towards the leading edge takes the song out, all but the one playing.
private struct SwipeToRemove: ViewModifier {
    let remove: () -> Void

    @Environment(\.theme) private var theme
    @State private var offset: CGFloat = 0
    @State private var swiping = false

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .background(alignment: .trailing) {
                if offset < -8 {
                    Image(systemName: "trash")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(theme.text)
                        .opacity(Double(min(1, -offset / 60)))
                        .padding(.trailing, 14)
                        .accessibilityHidden(true)
                }
            }
            .simultaneousGesture(
                // Measured on the screen, as the row slides out from under the finger.
                DragGesture(minimumDistance: 16, coordinateSpace: .global)
                    .onChanged { value in
                        // Across, not down: a finger scrolling the list is left to it.
                        guard abs(value.translation.width) > abs(value.translation.height) * 1.4 else { return }
                        swiping = true
                        offset = min(0, value.translation.width)
                    }
                    .onEnded { value in
                        guard swiping else { return }
                        swiping = false
                        if value.translation.width < -72 { remove() }
                        withAnimation(.snappy(duration: 0.22)) { offset = 0 }
                    }
            )
    }
}

/// The square that adds songs, which is there whether the queue holds any or not.
struct QueueAddSongsRow: View {
    let add: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: add) {
            HStack(spacing: QueueLayout.artGap) {
                RoundedRectangle(cornerRadius: QueueLayout.artRadius, style: .continuous)
                    .fill(theme.ink.opacity(0.16))
                    .frame(width: QueueLayout.art, height: QueueLayout.art)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(theme.text)
                    }
                    .accessibilityHidden(true)
                Text("Add Songs to Queue")
                    .scaledFont(QueueLayout.title)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: QueueLayout.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
    }
}
