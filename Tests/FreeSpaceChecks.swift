import Foundation

/// Space macOS can free on demand, shown beside the app's own free space figure.
@MainActor func checkFreeSpace() throws {
    let gb: Int64 = 1_000_000_000
    let volume = VolumePoint(date: Date(), total: 900 * gb, free: 400 * gb)
    func extra(_ available: Int64?, _ point: VolumePoint? = volume) -> Int64? { ReclaimableSpace.extra(available: available, volume: point) }
    try expect(extra(434 * gb) == 34 * gb && extra(401 * gb) == gb, "Show only what macOS can free beyond the free space on screen")
    try expect(extra(nil) == nil && extra(0) == nil && extra(434 * gb, nil) == nil, "An unreadable or unsupported estimate is not a measured zero")
    try expect(extra(400 * gb) == nil && extra(390 * gb) == nil && extra(401 * gb - 1) == nil, "Hide a negative or negligible difference")
    try expect(extra(901 * gb) == nil && extra(434 * gb, VolumePoint(date: Date(), total: 0, free: 0)) == nil, "Reject impossible capacities")
    try expect(ReclaimableSpace.read(at: URL(fileURLWithPath: "/no/such/volume")) == nil, "A missing volume has no estimate")
    let note = ReclaimableSpace.note(34 * gb)
    try expect(note.contains(diskText(34 * gb)) && note.contains("Finder"), "Say how much and why Finder differs")
}
