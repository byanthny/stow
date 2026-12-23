import Foundation

/// A move from a note's menu, among the notes the Notes section lists.
public enum NoteMove: Sendable {
    case up, down, top
}

/// The order after moving `id` past its listed neighbor. Notes that aren't listed, such as hidden ones or those
/// under cards, keep their places.
public func noteOrder(_ order: [UUID], moving id: UUID, _ move: NoteMove, listed: [UUID]) -> [UUID] {
    guard let index = listed.firstIndex(of: id) else { return order }
    switch move {
    case .up: return index > 0 ? placing(id, before: listed[index - 1], in: order) : order
    case .down: return index + 1 < listed.count ? placing(id, after: listed[index + 1], in: order) : order
    case .top: return index > 0 ? placing(id, before: listed[0], in: order) : order
    }
}

/// The order after dropping `id` onto `target`: a note dragged down lands after it, one dragged up before it.
public func noteOrder(_ order: [UUID], moving id: UUID, onto target: UUID) -> [UUID] {
    guard id != target, let from = order.firstIndex(of: id), let to = order.firstIndex(of: target) else {
        return order
    }
    return from < to ? placing(id, after: target, in: order) : placing(id, before: target, in: order)
}

private func placing(_ id: UUID, before target: UUID, in order: [UUID]) -> [UUID] {
    var moved = order.filter { $0 != id }
    guard let index = moved.firstIndex(of: target), order.contains(id) else { return order }
    moved.insert(id, at: index)
    return moved
}

private func placing(_ id: UUID, after target: UUID, in order: [UUID]) -> [UUID] {
    var moved = order.filter { $0 != id }
    guard let index = moved.firstIndex(of: target), order.contains(id) else { return order }
    moved.insert(id, at: index + 1)
    return moved
}
