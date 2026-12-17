import Foundation

extension DiaryStore {
    var sharingAvailable: Bool { service != nil && appleAccount?.needsLogin != true }

    func createShared(title: String, date: Date, name: String) async throws -> UUID {
        guard let service, !unreadable else { throw DiaryServiceError.notConfigured }
        let user = try await service.userID()
        let id = UUID()
        let state = try await service.create(id: id, title: title, date: Int(date.timeIntervalSince1970),
                                             dayZone: TimeZone.current.identifier, name: name)
        guard id == state.id, user == state.owner else { throw DiaryServiceError.invalidResponse }
        try await apply(state, as: user, joining: true)
        indexSharedBooks()
        return id
    }

    func inviteShared(id: UUID) async throws -> DiaryInvite {
        guard let service else { throw DiaryServiceError.notConfigured }
        guard let shared = book(id)?.sharing, shared.isOwner,
              try await service.userID() == shared.userID else { throw DiaryServiceError.forbidden }
        return try await service.invite(id: id)
    }

    func previewShared(token: String) async throws -> DiaryPreview {
        guard let service, !unreadable else { throw DiaryServiceError.notConfigured }
        guard let parsed = DiaryLink.token(from: token) else { throw DiaryServiceError.invalidInvite }
        return try await service.preview(token: parsed)
    }

    func openShared(id: UUID) async throws {
        guard let service, !unreadable else { throw DiaryServiceError.notConfigured }
        let user = try await service.userID()
        let state = try await service.read(id: id, revision: nil)
        guard state.id == id else { throw DiaryServiceError.invalidResponse }
        try await apply(state, as: user, joining: true)
        indexSharedBooks()
    }

    func joinShared(token: String, name: String) async throws -> UUID {
        guard let service, !unreadable else { throw DiaryServiceError.notConfigured }
        guard let parsed = DiaryLink.token(from: token) else { throw DiaryServiceError.invalidInvite }
        let user = try await service.userID()
        let state = try await service.join(token: parsed, name: name)
        try await apply(state, as: user, joining: true)
        indexSharedBooks()
        return state.id
    }

    func book(_ id: UUID) -> DiaryBook? {
        archive.books.first { $0.id == id }
    }

    /// Persisted snapshots are the baseline for edits. A relaunch can resume without a separate upload queue.
    func syncOnce(id: UUID, wait: Bool = false) async throws {
        guard let service else { throw DiaryServiceError.notConfigured }
        let user = try await service.userID()
        guard let book = book(id), let shared = book.sharing,
              user == shared.userID else { throw DiaryServiceError.forbidden }
        let state: SharedSnapshot
        var edit = shared.needsRead ? nil : book.nextSharedEdit
        switch edit {
        case .add(let photo):
            let bytes = try await Task.detached(priority: .utility) { try PhotoFiles.sharingJPEG(photo.source) }.value
            guard self.book(id)?.photos.contains(where: { $0.id == photo.id }) == true else { return }
            state = try await service.add(id: id, photoID: photo.id, minute: photo.minute, jpeg: bytes)
        case .remove(let photoID):
            state = try await service.remove(id: id, photoID: photoID)
        case .retime(let photoID, let minute):
            try recordSubmission(id: id) {
                $0.submittedRetime = SharedPhoto(id: photoID, minute: minute, uid: shared.userID)
            }
            state = try await service.retime(id: id, photoID: photoID, minute: minute)
        case .edit(let scene):
            try recordSubmission(id: id) { $0.submittedScene = scene }
            do {
                state = try await service.edit(id: id, revision: shared.base.revision, scene: scene)
            } catch DiaryServiceError.conflict {
                edit = nil
                state = try await service.read(id: id, revision: nil)
            }
        case nil:
            if wait && !shared.needsRead {
                guard syncDriver.focus == id || syncDriver.focus == nil else { return }
                let read = Task { try await service.read(id: id, revision: shared.base.revision) }
                syncDriver.listener = read
                defer { syncDriver.listener = nil }
                state = try await read.value
            } else {
                state = try await service.read(id: id, revision: nil)
            }
        }
        guard state.id == id else { throw DiaryServiceError.invalidResponse }
        if edit == nil && !shared.needsRead && shared.base == state { return }
        try await apply(state, as: shared.userID, acknowledging: edit)
    }

    private func recordSubmission(id: UUID, _ record: (inout SharedBinding) -> Void) throws {
        guard commit({ archive in
            guard let i = archive.books.firstIndex(where: { $0.id == id }),
                  var binding = archive.books[i].sharing else { return }
            record(&binding)
            archive.books[i].sharing = binding
        }) else { throw CocoaError(.fileWriteUnknown) }
    }

    func apply(_ state: SharedSnapshot, as user: String, joining: Bool = false, activate: Bool = true,
                       acknowledging edit: SharedEdit? = nil) async throws {
        guard let service, state.members.contains(where: { $0.uid == user }),
              state.members.count <= 8, state.photos.count <= 200 else { throw DiaryServiceError.invalidResponse }
        let prior = book(state.id)
        guard prior == nil ? joining : prior?.sharing?.userID == user else { throw DiaryServiceError.forbidden }
        let known = Set((prior?.photos ?? []).map(\.id)).union(prior?.pendingPhotoRemovals ?? [])
        var files: [UUID: String] = [:]
        // Only newly downloaded files are owned by this transaction.
        defer {
            let retained = Set(archive.books.flatMap { $0.photos.map(\.source) })
            for file in files.values where !retained.contains(file) { PhotoFiles.remove(file) }
        }
        for photo in state.photos where !known.contains(photo.id) && files[photo.id] == nil {
            let bytes = try await service.image(id: state.id, photoID: photo.id)
            guard bytes.count <= 700_000 else { throw DiaryServiceError.invalidResponse }
            files[photo.id] = try await Task.detached(priority: .utility) {
                try PhotoFiles.write(PhotoFiles.prepare(bytes))
            }.value
        }
        // Re-read after awaits to keep any shots or decorations added during download.
        let local = book(state.id)
        guard joining || local != nil else { return }
        if (local?.sharing?.base.revision ?? -1) > state.revision { return }
        let mapping = try memberIDs(state.members, user: user)
        var merged = try DiaryBook.reconciled(state, userID: user, people: mapping, sources: files,
                                              local: local, acknowledging: edit)
        if local == nil { DiaryLocalPreferences.load(uid: user).restore(&merged) }
        if merged == local && !joining { return }
        guard commit({ archive in
            if let i = archive.books.firstIndex(where: { $0.id == state.id }) {
                archive.books[i] = merged
                if joining && activate { archive.activeID = state.id }
            } else if activate {
                archive.insert(merged)
            } else {
                archive.books.append(merged)
            }
        }) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// UIDs, never a matching display name, connect the same friend across outings.
    private func memberIDs(_ members: [SharedMember], user: String) throws -> [String: Int] {
        var result = [user: 0]
        let remembered = DiaryLocalPreferences.load(uid: user).people
        for member in members where member.uid != user {
            if let existing = archive.books.lazy.compactMap({ $0.sharing?.people[member.uid] }).first, existing > 0 {
                result[member.uid] = existing
                continue
            }
            if let id = remembered[member.uid], CompanionDirectory.ids.contains(id), !result.values.contains(id) {
                result[member.uid] = id
                continue
            }
            let clean = CompanionDirectory.normalized(member.name)
            guard !clean.isEmpty else { throw DiaryServiceError.invalidResponse }
            var candidate = String(clean.prefix(12))
            var suffix = 1
            while CompanionDirectory.matching(candidate, lang: .system) != nil {
                suffix += 1
                let tail = " \(suffix)"
                candidate = String(clean.prefix(12 - tail.count)) + tail
            }
            guard let id = CompanionDirectory.add(candidate, lang: .system) else { throw DiaryServiceError.invalidResponse }
            result[member.uid] = id
        }
        return result
    }
}

/// One writer per archive. Only a foreground, open diary holds a live read.
/// A local change cancels that read immediately; writes finish even if the user switches books.
@MainActor final class DiarySyncDriver {
    private(set) var focus: UUID?
    var listener: Task<SharedSnapshot, Error>?
    private var foreground = false
    private var suspended = false

    func suspend() async {
        suspended = true
        listener?.cancel()
        delay?.cancel()
        worker?.cancel()
        await worker?.value
    }

    func resume(_ store: DiaryStore) {
        suspended = false
        retryAfter.removeAll()
        wake(store)
    }
    private var worker: Task<Void, Never>?
    private var retryAfter: [UUID: Date] = [:]
    private var refresh: [UUID] = []
    private var delay: Task<Void, Never>?

    func observe(_ store: DiaryStore, foreground: Bool, focus: UUID?) {
        if foreground && !self.foreground {
            refresh = store.archive.books.filter { $0.sharing != nil }.prefix(6).map(\.id)
            retryAfter.removeAll()
        }
        self.foreground = foreground
        self.focus = focus
        if let focus {
            retryAfter[focus] = nil
            refresh.removeAll { $0 == focus }
            refresh.insert(focus, at: 0)
        }
        wake(store)
    }

    func wake(_ store: DiaryStore) {
        listener?.cancel()
        delay?.cancel()
        guard !suspended, foreground, worker == nil, store.sharingAvailable else { return }
        worker = Task { [weak store] in
            defer { self.worker = nil }
            while foreground, let store, !Task.isCancelled {
                let books = store.archive.books.filter { $0.sharing != nil }
                let ready = books.filter { (retryAfter[$0.id] ?? .distantPast) <= Date() }
                let pending = ready.first { $0.hasPendingEdits }?.id
                let visible = ready.first { $0.id == focus }?.id
                let next = refresh.first { key in ready.contains { $0.id == key } }
                guard let id = pending ?? next ?? visible else {
                    guard books.contains(where: { $0.id == focus || $0.hasPendingEdits }) else { break }
                    await pause()
                    continue
                }
                refresh.removeAll { $0 == id }
                do {
                    try await store.syncOnce(id: id, wait: pending == nil && next == nil)
                    if store.syncIssues[id] != nil { store.syncIssues[id] = nil }
                    retryAfter[id] = nil
                } catch is CancellationError {
                    continue
                } catch URLError.cancelled {
                    continue
                } catch {
                    let reason = error as? DiaryServiceError ?? .unavailable
                    store.syncIssues[id] = reason
                    retryAfter[id] = Date().addingTimeInterval(reason == .unavailable ? 5 : 30)
                }
            }
        }
    }

    private func pause() async {
        let task = Task<Void, Never> { try? await Task.sleep(for: .seconds(2)) }
        delay = task
        await task.value
        delay = nil
    }
}
