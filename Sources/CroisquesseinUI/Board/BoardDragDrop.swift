import CroisquesseinKit
import SwiftUI

/// Dragging a board card onto an account card (S-34). A card carries its item's id as plain text,
/// and an account card that takes the drop finds the row in the snapshot's queue by that id
/// (`AccountDropTarget`). Text that names no row is not an item and is ignored.
public enum ItemDrag {
    /// What a dragged card carries: its item's id.
    public static func payload(_ id: String) -> String { id }

    /// The queue row the first dropped text naming one is, or nil when none does.
    public static func item(from payloads: [String], in items: [QueueItem]) -> QueueItem? {
        for payload in payloads {
            let id = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            if let item = items.first(where: { $0.id == id }) { return item }
        }
        return nil
    }
}

extension View {
    /// Lets this board card be dragged onto an account card, carrying `id`.
    func draggableItem(_ id: String) -> some View {
        draggable(ItemDrag.payload(id))
    }
}
