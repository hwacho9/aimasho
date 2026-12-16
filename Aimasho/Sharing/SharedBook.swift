import Foundation

/// Persist the last server version alongside the local diary so unsent edits survive a relaunch.
struct SharedBinding: Codable, Equatable {
    var base: SharedSnapshot
    var userID: String
    var people: [String: Int]
    // Resolve interrupted requests before sending a later edit to the same page or photo.
    var submittedScene: SharedScene?
    var submittedRetime: SharedPhoto?

    var needsRead: Bool { submittedScene != nil || submittedRetime != nil }

    var isOwner: Bool { base.owner == userID }
}

enum SharedEdit: Equatable {
    case add(DiaryPhoto)
    case remove(UUID)
    case retime(UUID, Int)
    case edit(SharedScene)
}

extension DiaryBook {
    var hasPendingEdits: Bool { sharing?.needsRead == true || nextSharedEdit != nil }

    /// Send one change at a time, then recompute against the acknowledged revision.
    var nextSharedEdit: SharedEdit? {
        guard let sharing else { return nil }
        if let removed = pendingPhotoRemovals?.first { return .remove(removed) }
        let base = sharing.base
        let localIDs = Set(photos.map(\.id))
        for photo in base.photos where photo.uid == sharing.userID && !localIDs.contains(photo.id) {
            return .remove(photo.id)
        }
        let previous = Dictionary(base.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for photo in photos where photo.person == 0 {
            guard let old = previous[photo.id] else { return .add(photo) }
            if old.uid == sharing.userID, old.minute != photo.minute { return .retime(photo.id, photo.minute) }
        }
        for hour in Set(base.scenes.map(\.hour)).union(scenes.keys).sorted() {
            let old = base.scene(at: hour)
            let desired = old.applying(scene(at: hour), since: old, userID: sharing.userID)
            if desired != old { return .edit(desired) }
        }
        return nil
    }

    static func reconciled(_ snapshot: SharedSnapshot, userID: String, people: [String: Int],
                           sources: [UUID: String], local: DiaryBook?,
                           acknowledging sent: SharedEdit? = nil) throws -> DiaryBook {
        if let local {
            guard local.id == snapshot.id, let binding = local.sharing, binding.userID == userID,
                  binding.base.id == snapshot.id, binding.base.owner == snapshot.owner else {
                throw DiaryServiceError.invalidResponse
            }
            if snapshot.revision < binding.base.revision { return local }
        }
        let members = Set(snapshot.members.map(\.uid))
        let mapping = people.filter { members.contains($0.key) }
        guard members.count == snapshot.members.count, members.contains(snapshot.owner),
              mapping[userID] == 0, Set(mapping.values).count == members.count,
              mapping.values.allSatisfy({ $0 >= 0 }),
              Set(snapshot.photos.map(\.id)).count == snapshot.photos.count,
              Set(snapshot.scenes.map(\.hour)).count == snapshot.scenes.count else {
            throw DiaryServiceError.invalidResponse
        }

        // A write may finish after another local edit. Compare against what we sent, so that
        // an undo or a second edit made while the request was running is still pending.
        var previous = local?.sharing?.base
        var removed = local?.pendingPhotoRemovals ?? []
        switch sent {
        case .add(let photo):
            // A retried upload keeps the minute of the first successful request. A later
            // change to that minute still needs its own retime operation.
            let stored = snapshot.photos.first { $0.id == photo.id }
            previous?.photos.append(stored ?? SharedPhoto(id: photo.id, minute: photo.minute, uid: userID))
        case .remove(let id):
            previous?.photos.removeAll { $0.id == id }
            removed.remove(id)
        case .retime(let id, let minute):
            if let index = previous?.photos.firstIndex(where: { $0.id == id }) {
                previous?.photos[index].minute = minute
            }
        case .edit(let scene):
            previous?.scenes.removeAll { $0.hour == scene.hour }
            previous?.scenes.append(scene)
        case nil:
            // After a lost response, a local undo can look identical to the old baseline.
            // Use the submitted values for fields the server actually accepted.
            if let attempted = local?.sharing?.submittedScene, var old = previous?.scene(at: attempted.hour) {
                let remote = snapshot.scene(at: attempted.hour)
                if remote.title == attempted.title { old.title = attempted.title }
                old.notes = old.notes.confirming(attempted.notes, against: remote.notes)
                old.stickers = old.stickers.confirming(attempted.stickers, against: remote.stickers)
                previous?.scenes.removeAll { $0.hour == old.hour }
                previous?.scenes.append(old)
            }
            if let proposed = local?.sharing?.submittedRetime,
               snapshot.photos.contains(proposed),
               let index = previous?.photos.firstIndex(where: { $0.id == proposed.id }) {
                previous?.photos[index] = proposed
            }

        }

        let binding = SharedBinding(base: snapshot, userID: userID, people: mapping)
        var book = DiaryBook(id: snapshot.id, title: snapshot.title,
                             date: Date(timeIntervalSince1970: TimeInterval(snapshot.date)),
                             people: mapping.values.sorted(), paperID: local?.paperID, dayZone: snapshot.dayZone)
        book.sharing = binding
        book.pendingPhotoRemovals = removed.isEmpty ? nil : removed
        book.photos = try binding.mergedPhotos(previous: previous?.photos ?? [], local: local?.photos ?? [],
                                               sources: sources, removed: removed)
        for hour in Set(snapshot.scenes.map(\.hour)).union(local?.scenes.keys.map { $0 } ?? []) {
            guard (0..<24).contains(hour) else { throw DiaryServiceError.invalidResponse }
            var scene = snapshot.scene(at: hour)
            guard Set(scene.notes.map(\.id)).count == scene.notes.count,
                  Set(scene.stickers.map(\.id)).count == scene.stickers.count else {
                throw DiaryServiceError.invalidResponse
            }
            if let previous, let local {
                scene = scene.applying(local.scene(at: hour), since: previous.scene(at: hour), userID: userID)
            }
            let notes = try scene.notes.map { note in
                guard let person = mapping[note.uid] else { throw DiaryServiceError.invalidResponse }
                return DiaryNote(id: note.id, person: person, body: note.body, x: note.x, y: note.y, page: note.page)
            }
            book.edit(hour) { $0 = DiaryScene(title: scene.title, notes: notes, stickers: scene.stickers) }
        }
        return book
    }
}

private extension SharedBinding {
    func mergedPhotos(previous: [SharedPhoto], local: [DiaryPhoto], sources: [UUID: String],
                      removed: Set<UUID>) throws -> [DiaryPhoto] {
        let before = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let cached = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var photos: [DiaryPhoto] = []
        for remote in base.photos {
            let id = remote.id
            let old = before[id]
            let copy = cached[id]
            guard let person = people[remote.uid], (0..<1440).contains(remote.minute),
                  old == nil || old?.uid == remote.uid, copy == nil || copy?.person == person else {
                throw DiaryServiceError.invalidResponse
            }
            if person == 0, removed.contains(id) || (old != nil && copy == nil) { continue }
            guard let source = copy?.source ?? sources[id] else { throw DiaryServiceError.invalidResponse }
            var minute = remote.minute
            if person == 0, let copy, copy.minute != old?.minute { minute = copy.minute }
            photos.append(DiaryPhoto(id: id, source: source, minute: minute, person: person,
                                     isPick: copy?.isPick == true))
        }
        // Missing from both versions means a new local shot. Missing only from the newest
        // version means the photographer deleted it, even if somebody starred their copy.
        let remoteIDs = Set(base.photos.map(\.id))
        photos += local.filter {
            $0.person == 0 && before[$0.id] == nil && !remoteIDs.contains($0.id) && !removed.contains($0.id)
        }
        return photos.sorted { $0.minute < $1.minute }
    }
}

private extension SharedSnapshot {
    func scene(at hour: Int) -> SharedScene {
        scenes.first { $0.hour == hour } ?? SharedScene(hour: hour, title: "", notes: [], stickers: [])
    }
}

private extension SharedScene {
    /// Members decorate the same page, but only the author can change their own note.
    func applying(_ local: DiaryScene, since base: SharedScene, userID: String) -> SharedScene {
        let own = local.notes.filter { $0.person == 0 }.map { SharedNote(id: $0.id, uid: userID, body: $0.body, x: $0.x, y: $0.y, page: $0.page) }
        return SharedScene(
            hour: hour, title: local.title == base.title ? title : local.title,
            notes: merge(notes, base: base.notes, local: own) { $0.uid == userID },
            stickers: merge(stickers, base: base.stickers, local: local.stickers)
        )
    }

    /// Keep server order. Deletion on either side takes precedence over touching an existing item.
    /// Concurrent additions have distinct IDs, so both appear even when they share the same hour.
    private func merge<T: Identifiable & Equatable>(_ remote: [T], base: [T], local: [T],
                                                    editable: (T) -> Bool = { _ in true }) -> [T] {
        let merged = remote.compactMap { item -> T? in
            guard editable(item) else { return item }
            let current = local.first { $0.id == item.id }
            // A new ID on both sides is an earlier version of the same unacknowledged edit.
            guard let old = base.first(where: { $0.id == item.id }) else { return current ?? item }
            return current == old ? item : current
        }
        let known = Set(remote.map(\.id)).union(base.map(\.id))
        return merged + local.filter { !known.contains($0.id) }
    }
}

private extension Array where Element: Identifiable & Equatable {
    func confirming(_ attempted: Self, against remote: Self) -> Self {
        let changed = attempted.filter { remote.contains($0) && !contains($0) }
        let replaced = Set(changed.map(\.id))
        return filter { !replaced.contains($0.id) } + changed
    }
}
