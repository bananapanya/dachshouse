import Foundation
import CoreGraphics

struct WidgetBoard: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        let id: String
        var options: WidgetOptions
        var frameName: String { id == "main" ? "DachsWidget" : "DachsWidget-" + id }
    }

    private(set) var items = [Item(id: "main", options: WidgetOptions(skin: .porcelain, layout: .instruments))]
    var selection = "main"
    var hasVisibleItems: Bool { items.contains { $0.options.enabled } }

    static func restore(from preferences: UserDefaults) -> Self {
        let decoder = JSONDecoder()
        if let data = preferences.data(forKey: "widgetBoard"),
           let board = try? decoder.decode(Self.self, from: data) { return board }
        var board = Self()
        if let data = preferences.data(forKey: "widgetOptions"),
           let old = try? decoder.decode(WidgetOptions.self, from: data) { board.items[0].options = old }
        return board
    }

    subscript(id: String) -> WidgetOptions {
        get { items.first { $0.id == id }?.options ?? WidgetOptions() }
        set {
            guard let index = items.firstIndex(where: { $0.id == id }) else { return }
            items[index].options = newValue
        }
    }

    @discardableResult mutating func add(copy: Bool = false) -> String {
        var options = self[selection]
        if !copy {
            options = WidgetOptions(skin: .aurora, layout: .mix)
            if items.contains(where: { $0.options.design == .mix }) {
                let preset = WidgetPreset.all.first { pick in
                    !items.contains { $0.options.shows(pick) }
                }
                if let preset { options.apply(preset) }
            }
        }
        options.enabled = true
        selection = UUID().uuidString
        items.append(Item(id: selection, options: options))
        return selection
    }

    mutating func remove(_ id: String) {
        guard items.count > 1, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: index)
        if selection == id { selection = items[min(index, items.count - 1)].id }
    }

    func needsNetwork(visible: Set<String>) -> Bool {
        items.contains { visible.contains($0.id) && $0.options.enabled && $0.options.needsNetwork }
    }

    // Try open corners in reading order before cascading on a full desktop.
    static func place(size: CGSize, in frame: CGRect, occupied: [CGRect]) -> CGRect {
        let margin: CGFloat = 16, gap: CGFloat = 12
        let xs = [frame.maxX - margin] + occupied.map { $0.minX - gap }
        let ys = [frame.maxY - margin] + occupied.map { $0.minY - gap }
        for y in Set(ys).sorted(by: >) {
            for x in Set(xs).sorted(by: >) {
                let rect = CGRect(x: x-size.width, y: y-size.height, width: size.width, height: size.height)
                if frame.contains(rect) && !occupied.contains(where: { $0.insetBy(dx: -gap/2, dy: -gap/2).intersects(rect) }) {
                    return rect
                }
            }
        }
        let offset = CGFloat(occupied.count % 12) * 18 + margin
        return CGRect(x: max(frame.minX, frame.maxX-size.width-offset), y: max(frame.minY, frame.maxY-size.height-offset),
                      width: size.width, height: size.height)
    }
}

// One unknown metric or a damaged panel must not discard the rest of the board.
struct SavedWidgetElement<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) { value = try? Value(from: decoder) }
}

extension WidgetBoard {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let saved = try c.decode([SavedWidgetElement<Item>].self, forKey: .items)
        var ids = Set<String>()
        items = saved.compactMap(\.value).filter { !$0.id.isEmpty && ids.insert($0.id).inserted }
        guard let first = items.first else {
            throw DecodingError.dataCorruptedError(forKey: .items, in: c, debugDescription: "No readable widget")
        }
        let selected = try? c.decode(String.self, forKey: .selection)
        selection = selected.flatMap { ids.contains($0) ? $0 : nil } ?? first.id
    }
}
