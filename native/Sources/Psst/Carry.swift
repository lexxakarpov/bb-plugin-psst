import PsstCore
import SwiftUI

/// A thread that is taken by its name and put somewhere in the window. Or a file, which has no status.
struct Carried: Equatable {
    let id: String, title: String, status: ThreadStatus?
    /// In the window, like the places it can be put.
    var point: CGPoint
}
enum Carry { case to(CGPoint), drop, cancel }
/// Where the chats are in the window as it is, in a narrow one, and in the wide one it may turn into. Nil: it does not.
struct Boards {
    var now = CGRect.zero, narrow = CGRect.zero, wide: CGRect?
    static let none = Boards()
}

extension IslandModel {
    func carry(_ id: String, _ step: Carry, on boards: Boards) {
        switch step {
        case .to(let point):
            if carried?.id != id {
                let file = Tiles.owner(of: id).flatMap { sheets[$0] }, thread = info(id)
                guard wide, let title = file?.name ?? thread?.title else { return }
                menu = nil
                withAnimation(.easeOut(duration: 0.14)) { (carried, carriedId) = (Carried(id: id, title: title, status: thread?.status, point: point), id) }
            } else { carried?.point = point }
            let room = room(for: id, at: point, on: boards), next: Landing?
            make(room, on: boards)
            if let room { next = Landing(frame: room.frame(in: room == berth ? boards.wide! : boards.narrow), spot: room.spot) } else { next = landing(of: id, at: point, on: boards.wide != nil && several == false ? boards.narrow : boards.now) }
            if next != landing { withAnimation(landing == nil || next == nil ? .easeOut(duration: 0.14) : Motion.small) { landing = next } }
        case .drop, .cancel:
            guard carried?.id == id else { return }
            let landing = landing
            withAnimation(.easeOut(duration: 0.16)) { (carried, carriedId, self.landing) = (nil, nil, nil) }
            berthing?.cancel()
            (berthing, nextBerth) = (nil, nil)
            guard case .drop = step, let landing else { return take(nil) }
            if let spot = landing.spot { place(id, at: spot) } else { take(nil); openChat(id) }
        }
    }

    /// The window becomes wider for another column, before the thread that will stand there is let go.
    private func room(for id: String, at point: CGPoint, on boards: Boards) -> Berth? {
        guard settings?.widen == true, layer == .chat, let tiles, let wide = boards.wide else { return nil }
        return Berth(for: id, at: point, after: berth, among: tiles, narrow: boards.narrow, wide: wide)
    }
    private func make(_ room: Berth?, on boards: Boards) {
        guard room != berth else { berthing?.cancel(); return (berthing, nextBerth) = (nil, nil) }
        guard let room, berth == nil else { berthing?.cancel(); (berthing, nextBerth) = (nil, nil); return take(room) }
        guard room != nextBerth else { return }
        berthing?.cancel()
        nextBerth = room
        berthing = Task {
            // On its way across the window it passes places it is not meant for.
            do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
            (berthing, nextBerth) = (nil, nil)
            guard carried?.id == room.id, tiles == room.before, layer == .chat, let wide = boards.wide else { return }
            take(room)
            // It grows together with the window, a frame later, so that it never sticks out of it.
            withAnimation(.spring(response: 0.34, dampingFraction: 1).delay(1.0 / 60)) { landing = Landing(frame: room.frame(in: wide), spot: room.spot) }
        }
    }
    /// Just where the chat will be, once the others have made room for it.
    private func landing(of id: String, at point: CGPoint, on board: CGRect) -> Landing? {
        guard board.contains(point) else { return nil }
        guard layer == .chat, let tiles else { return Landing(frame: board, spot: nil) }
        guard let spot = tiles.spot(for: id, at: CGPoint(x: point.x - board.minX, y: point.y - board.minY), in: board.size),
              // In the place of the only chat, it has the window for itself.
              let frame = !tiles.contains(id) && tiles.chats.count == 1 && spot == .over(tiles.chats[0]) ? CGRect(x: 0, y: 0, width: 1, height: 1) : tiles.placing(id, at: spot).frames[id] else { return nil }
        return Landing(frame: CGRect(x: board.minX + frame.minX * board.width, y: board.minY + frame.minY * board.height,
                                     width: frame.width * board.width, height: frame.height * board.height), spot: spot)
    }

    struct Landing: Equatable {
        let frame: CGRect
        /// Nil: there are no other chats around it.
        let spot: Tiles.Spot?
        /// It reaches down to the edge of the window and follows its corners.
        var whole = false
    }
}

/// The place a thread will take, and the thread itself under the pointer.
struct CarryLayer: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        ZStack(alignment: .topLeading) {
            if let landing = model.landing {
                let place = landing.frame, shape = RoundedRectangle(cornerRadius: landing.whole ? 23 : 14, style: .continuous)
                shape.fill(.white.opacity(0.10))
                    .overlay(shape.strokeBorder(.white.opacity(0.38), lineWidth: 1))
                    .padding(5)
                    .frame(width: place.width, height: place.height).offset(x: place.minX, y: place.minY)
                    .transition(.opacity)
            }
            if let carried = model.carried {
                HStack(spacing: 8) {
                    if let status = carried.status { StatusDot(status: status) } else { Image(systemName: "doc.text").font(.system(size: 12)).foregroundStyle(Ink.soft) }
                    Text(carried.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.text).lineLimit(1)
                }
                .padding(.horizontal, 12).frame(height: 32)
                .background(Color(white: 0.17).opacity(0.94), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                .frame(width: 220, alignment: .leading)
                .offset(x: carried.point.x + 10, y: carried.point.y + 8)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
