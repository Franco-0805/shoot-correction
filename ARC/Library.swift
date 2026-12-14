import Foundation
import Combine

enum LibraryError: LocalizedError {
    case name, unavailable, empty, duplicate
    var errorDescription: String? {
        switch self {
        case .name: return "Enter a player or style name (up to 50 characters)."
        case .unavailable: return "The reference file could not be read. Existing data has been left untouched."
        case .empty: return "Mark events or choose another clip to get measurements first."
        case .duplicate: return "This clip already contributes to that profile. Use a different shot to add a sample."
        }
    }
}

@MainActor
final class ReferenceLibrary: ObservableObject {
    @Published private(set) var profiles: [PlayerProfile] = []
    private(set) var unreadable = false
    private let file: URL
    init(file: URL = URL.applicationSupportDirectory
        .appendingPathComponent("ARC-ShotStudio").appendingPathComponent("profiles-v1.json")) {
        self.file = file
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                profiles = try JSONDecoder().decode([PlayerProfile].self, from: Data(contentsOf: file))
            } catch { unreadable = true }
        }
    }

    @discardableResult func save(_ shot: ShotSummary, as input: String) throws -> UUID {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty && name.count <= 50 else { throw LibraryError.name }
        guard !shot.readings.isEmpty else { throw LibraryError.empty }
        var updated = profiles
        let id: UUID
        if let index = updated.firstIndex(where: {
            $0.matches(shot) && $0.hand == shot.hand && $0.name.caseInsensitiveCompare(name) == .orderedSame
        }) {
            guard !updated[index].shots.contains(where: { $0.id == shot.id }) else { throw LibraryError.duplicate }
            updated[index].shots.append(shot)
            id = updated[index].id
        } else {
            let profile = PlayerProfile(name: name, shot: shot)
            updated.insert(profile, at: 0)
            id = profile.id
        }
        try write(updated)
        return id
    }

    func remove(_ id: UUID) throws { try write(profiles.filter { $0.id != id }) }

    private func write(_ updated: [PlayerProfile]) throws {
        guard !unreadable else { throw LibraryError.unavailable }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(updated)
        try data.write(to: file, options: .atomic)
        profiles = updated
    }
}
