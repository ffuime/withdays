import Foundation
import Observation
import UIKit

/// A folder in Noto. Folders nest: `parent` is nil at the top.
struct NotoFolder: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var parent: UUID?
    var order: Double
    var pinned = false
}

/// What Noto keeps about a note apart from its text: shown in the lists without opening the note.
struct NotoNote: Codable, Identifiable, Hashable {
    var id = UUID()
    var title = ""
    /// The first lines after the title, for the lists. Always empty for a locked note.
    var preview = ""
    var created = Date()
    var updated = Date()
    var folder: UUID?
    var pinned = false
    var locked = false
    /// Set when the note is in 最近削除した項目; removed for good seven days later.
    var deletedAt: Date?
    /// "light" or "dark" for this note only; nil follows the app.
    var theme: String?

    var isDeleted: Bool { deletedAt != nil }
}

/// Noto's notes and folders, kept on the device only (Application Support/Noto):
/// index.json for folders and the notes' details, notes/<id>/content for each note's text with its formatting,
/// and notes/<id>/files/ for its pictures and files.
@MainActor
@Observable
final class NotoStore {
    static let shared = NotoStore()
    /// How long a deleted note stays in 最近削除した項目.
    static let keepDeleted: TimeInterval = 7 * 24 * 60 * 60

    private(set) var folders: [NotoFolder] = []
    private(set) var notes: [NotoNote] = []
    /// Notes opened with Face ID / the passcode since they were last locked again.
    var unlocked: Set<UUID> = []
    /// Each note's plain text, for searching the whole note.
    @ObservationIgnored private var textCache: [UUID: String] = [:]

    private struct Index: Codable {
        var folders: [NotoFolder]
        var notes: [NotoNote]
    }

    private let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Noto", isDirectory: true)
    }()

    private var indexURL: URL { root.appendingPathComponent("index.json") }

    private init() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL), let index = try? JSONDecoder().decode(Index.self, from: data) {
            folders = index.folders
            notes = index.notes
        }
        purgeExpired()
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(Index(folders: folders, notes: notes)) else { return }
        try? data.write(to: indexURL, options: [.atomic, .completeFileProtection])
    }

    // MARK: Notes

    func note(_ id: UUID) -> NotoNote? { notes.first { $0.id == id } }

    func noteFolder(_ id: UUID) -> URL {
        root.appendingPathComponent("notes", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func filesFolder(_ id: UUID) -> URL {
        let folder = noteFolder(id).appendingPathComponent("files", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @discardableResult
    func createNote(in folder: UUID?) -> NotoNote {
        let note = NotoNote(folder: folder)
        notes.append(note)
        saveIndex()
        return note
    }

    func update(_ id: UUID, _ change: (inout NotoNote) -> Void) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        change(&notes[index])
        saveIndex()
    }

    /// Saves the text: the content file first, then the title and preview the lists show.
    func save(_ id: UUID, content: NSAttributedString) {
        let folder = noteFolder(id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = NotoCodec.encode(content) {
            try? data.write(to: folder.appendingPathComponent("content"), options: [.atomic, .completeFileProtection])
        }
        textCache[id] = content.string
        let (title, preview) = NotoCodec.summary(content.string)
        update(id) { note in
            note.title = title
            note.preview = note.locked ? "" : preview
            note.updated = Date()
        }
    }

    func content(_ id: UUID) -> NSAttributedString {
        let file = noteFolder(id).appendingPathComponent("content")
        guard let data = try? Data(contentsOf: file) else { return NSAttributedString() }
        return NotoCodec.decode(data, files: filesFolder(id)) ?? NSAttributedString()
    }

    /// The note's whole text, for search. Locked notes are searched by title only.
    func searchText(_ id: UUID) -> String {
        if let text = textCache[id] { return text }
        let text = content(id).string
        textCache[id] = text
        return text
    }

    /// A note left with no text and no pictures or files isn't kept.
    func discardIfEmpty(_ id: UUID) {
        guard let note = note(id), !note.isDeleted else { return }
        let text = content(id)
        var hasFile = false
        text.enumerateAttribute(.notoFile, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            if value != nil { hasFile = true; stop.pointee = true }
        }
        if text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !hasFile {
            deleteForever([id])
        }
    }

    func moveToTrash(_ ids: Set<UUID>) {
        for index in notes.indices where ids.contains(notes[index].id) {
            notes[index].deletedAt = Date()
            notes[index].pinned = false
        }
        saveIndex()
    }

    /// Back to the folder it was in, or the top if that folder is gone.
    func restore(_ id: UUID) {
        update(id) { note in
            note.deletedAt = nil
            if let folder = note.folder, !folders.contains(where: { $0.id == folder }) { note.folder = nil }
        }
    }

    func deleteForever(_ ids: Set<UUID>) {
        for id in ids {
            try? FileManager.default.removeItem(at: noteFolder(id))
            textCache[id] = nil
        }
        notes.removeAll { ids.contains($0.id) }
        saveIndex()
    }

    func purgeExpired() {
        let limit = Date().addingTimeInterval(-Self.keepDeleted)
        let expired = Set(notes.filter { ($0.deletedAt ?? .distantFuture) < limit }.map(\.id))
        if !expired.isEmpty { deleteForever(expired) }
    }

    /// A copy with its text, formatting, pictures and files.
    @discardableResult
    func duplicate(_ id: UUID) -> NotoNote? {
        guard let original = note(id) else { return nil }
        var copy = original
        copy.id = UUID()
        copy.created = Date()
        copy.updated = Date()
        copy.pinned = false
        let from = noteFolder(id)
        let to = noteFolder(copy.id)
        try? FileManager.default.copyItem(at: from, to: to)
        notes.append(copy)
        saveIndex()
        return copy
    }

    func move(_ ids: Set<UUID>, to folder: UUID?) {
        for index in notes.indices where ids.contains(notes[index].id) {
            notes[index].folder = folder
        }
        saveIndex()
    }

    // MARK: Folders

    func folder(_ id: UUID?) -> NotoFolder? { id.flatMap { id in folders.first { $0.id == id } } }

    func children(of parent: UUID?) -> [NotoFolder] {
        folders.filter { $0.parent == parent }.sorted { ($0.pinned ? 0 : 1, $0.order) < ($1.pinned ? 0 : 1, $1.order) }
    }

    /// The folder and every folder inside it.
    func subtree(_ id: UUID) -> Set<UUID> {
        var result: Set<UUID> = [id]
        for child in folders where child.parent == id { result.formUnion(subtree(child.id)) }
        return result
    }

    /// Notes (not deleted) in the folder and its subfolders.
    func count(in id: UUID) -> Int {
        let ids = subtree(id)
        return notes.filter { !$0.isDeleted && $0.folder.map(ids.contains) == true }.count
    }

    @discardableResult
    func createFolder(_ name: String, in parent: UUID?) -> NotoFolder {
        let order = (children(of: parent).map(\.order).max() ?? 0) + 1
        let folder = NotoFolder(name: name, parent: parent, order: order)
        folders.append(folder)
        saveIndex()
        return folder
    }

    func renameFolder(_ id: UUID, _ name: String) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].name = name
        saveIndex()
    }

    func togglePin(folder id: UUID) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].pinned.toggle()
        saveIndex()
    }

    /// Moves a folder under another (nil: the top). Refused into itself or one of its own folders.
    func moveFolder(_ id: UUID, to parent: UUID?) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        if let parent, subtree(id).contains(parent) { return }
        folders[index].parent = parent
        folders[index].order = (children(of: parent).map(\.order).max() ?? 0) + 1
        saveIndex()
    }

    /// Reorders folders that share a parent.
    func reorderFolders(in parent: UUID?, from source: IndexSet, to destination: Int) {
        var siblings = children(of: parent)
        siblings.move(fromOffsets: source, toOffset: destination)
        for (order, folder) in siblings.enumerated() {
            if let index = folders.firstIndex(where: { $0.id == folder.id }) { folders[index].order = Double(order) }
        }
        saveIndex()
    }

    /// Deletes a folder and the folders in it. Their notes are not lost: they go to 最近削除した項目, and come back
    /// to the top level if restored.
    func deleteFolder(_ id: UUID) {
        let ids = subtree(id)
        for index in notes.indices where notes[index].folder.map(ids.contains) == true {
            if notes[index].deletedAt == nil { notes[index].deletedAt = Date() }
            notes[index].folder = nil
            notes[index].pinned = false
        }
        folders.removeAll { ids.contains($0.id) }
        saveIndex()
    }

    /// The folder's place, as "Parent › Child".
    func path(_ id: UUID?) -> String {
        var names: [String] = []
        var current = folder(id)
        while let folder = current {
            names.insert(folder.name, at: 0)
            current = self.folder(folder.parent)
        }
        return names.joined(separator: " › ")
    }

    // MARK: Attachments

    /// Copies a picture or file into the note's folder and returns its name there.
    func addFile(_ data: Data, ext: String, to note: UUID) -> String? {
        let name = UUID().uuidString + (ext.isEmpty ? "" : "." + ext)
        let url = filesFolder(note).appendingPathComponent(name)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return name
        } catch {
            return nil
        }
    }
}

/// How a note's text is written to disk. Formatting and list state are attributes of the text; pictures, files and
/// checkboxes are written as markers (their bytes live in the note's files folder) and rebuilt on reading.
enum NotoCodec {
    private static let version = 1

    static func encode(_ text: NSAttributedString) -> Data? {
        let plain = NSMutableAttributedString(attributedString: text)
        plain.enumerateAttribute(.attachment, in: NSRange(location: 0, length: plain.length)) { value, range, _ in
            if value != nil { plain.removeAttribute(.attachment, range: range) }
        }
        let wrapper: [String: Any] = ["version": version, "text": plain]
        return try? NSKeyedArchiver.archivedData(withRootObject: wrapper, requiringSecureCoding: false)
    }

    static func decode(_ data: Data, files: URL) -> NSAttributedString? {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        unarchiver.requiresSecureCoding = false
        defer { unarchiver.finishDecoding() }
        guard let object = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? [String: Any],
              let text = object["text"] as? NSAttributedString else { return nil }
        let result = NSMutableAttributedString(attributedString: text)
        NotoAttachments.rebuild(in: result, files: files)
        return result
    }

    /// The title (first line with text) and the preview (the next lines with text, up to two).
    static func summary(_ string: String) -> (String, String) {
        let lines = string
            .replacingOccurrences(of: "\u{FFFC}", with: "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let title = lines.first.map { String($0.prefix(80)) } ?? ""
        let preview = lines.dropFirst().prefix(2).joined(separator: "\n")
        return (title, String(preview.prefix(160)))
    }
}
