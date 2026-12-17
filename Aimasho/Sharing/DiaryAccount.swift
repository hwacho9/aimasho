import Foundation

extension DiaryStore {
    var appleClient: FirebaseDiaryService? {
        guard let client = service as? FirebaseDiaryService, client.supportsApple else { return nil }
        return client
    }

    var visibleArchive: DiaryArchive {
        guard appleAccount?.needsLogin == true else { return archive }
        var local = archive
        local.books.removeAll { $0.sharing != nil }
        return local
    }

    private var participants: Set<String> {
        Set(archive.books.compactMap { $0.sharing?.userID })
    }

    private func sharedIDs(for uid: String) throws -> Set<UUID> {
        guard participants.isSubset(of: [uid]) else { throw AppleLoginError.conflict }
        return Set(archive.books.filter { $0.sharing?.userID == uid }.map(\.id))
    }

    // A guest with books must link the current UID. A fresh installation may
    // sign in directly without creating a second anonymous Firebase account.
    func appleMode(account: AppleAccount?) throws -> AppleLoginMode {
        guard !unreadable, participants.count <= 1 else { throw AppleLoginError.conflict }
        if let account {
            guard participants.isSubset(of: [account.uid]) else { throw AppleLoginError.conflict }
            return .recover(uid: account.uid)
        }
        if let uid = participants.first { return .link(uid: uid) }
        return .signIn
    }

    func indexSharedBooks() {
        guard let client = appleClient, !accountBusy, !participants.isEmpty else { return }
        Task {
            do {
                guard let account = try await client.appleAccount(), !account.needsLogin else { return }
                let ids = try sharedIDs(for: account.uid)
                _ = try await client.directory(ids: ids, uid: account.uid)
                indexNeedsRetry = false
            } catch { indexNeedsRetry = true }
        }
    }

    func connectApple(_ proof: AppleProof, mode: AppleLoginMode) async throws {
        guard let client = appleClient, !accountBusy else { throw AppleLoginError.busy }
        accountBusy = true
        defer { accountBusy = false; syncDriver.resume(self) }
        await syncDriver.suspend()
        let current = try appleMode(account: await client.appleAccount())
        if current != mode {
            // ThisDeviceOnly credentials are not migrated with a restored archive.
            // An already-linked owner can recover, but cannot swap in another UID.
            guard case .link(let uid) = current, mode == .recover(uid: uid) else { throw AppleLoginError.conflict }
        }
        _ = try await client.authenticateApple(proof, mode: mode)
        appleAccount = try await client.appleAccount()
    }

    /// Index only shared books. The index does not confer access to an album.
    /// Fetch missing books in small batches, leaving the currently open page in place.
    func restoreAppleBooks() async throws -> Int {
        guard let client = appleClient, !accountBusy, !unreadable else { throw AppleLoginError.busy }
        accountBusy = true
        defer { accountBusy = false }
        guard let account = try await client.appleAccount(), !account.needsLogin else {
            throw DiaryServiceError.authentication
        }
        let local = try sharedIDs(for: account.uid)
        indexNeedsRetry = true
        let known = try await client.directory(ids: local, uid: account.uid)
        indexNeedsRetry = false
        let ordered = known.subtracting(local).sorted { $0.uuidString < $1.uuidString }
        let next = restoreCursor.flatMap { cursor in ordered.firstIndex { $0.uuidString > cursor.uuidString } } ?? 0
        let missing = Array(ordered[next...])
        var restored = 0
        for id in missing.prefix(10) {
            try Task.checkCancellation()
            guard book(id) == nil else { restoreCursor = id; continue }
            do {
                let state = try await client.read(id: id, revision: nil)
                guard state.id == id else { throw DiaryServiceError.invalidResponse }
                try await apply(state, as: account.uid, joining: true, activate: false)
                restoreCursor = id
                restored += 1
            } catch DiaryServiceError.forbidden {
                restoreCursor = id
                // A stale index entry must never expose a former member's photos.
                continue
            }
        }
        indexNeedsRetry = missing.count > 10
        if !indexNeedsRetry { restoreCursor = nil }
        return restored
    }

    func disconnectApple() async throws {
        guard let client = appleClient, !accountBusy, !unreadable else { throw AppleLoginError.busy }
        accountBusy = true
        defer { accountBusy = false; syncDriver.resume(self) }
        await syncDriver.suspend()
        guard let account = try await client.appleAccount() else { throw DiaryServiceError.authentication }
        let ids = try sharedIDs(for: account.uid)
        guard !archive.books.contains(where: { $0.hasPendingEdits }) else { throw AppleLoginError.pendingEdits }
        if !ids.isEmpty {
            _ = try await client.directory(ids: ids, uid: account.uid)
            guard try sharedIDs(for: account.uid) == ids, !archive.books.contains(where: { $0.hasPendingEdits }) else {
                throw AppleLoginError.pendingEdits
            }
            try DiaryLocalPreferences.remember(archive.books, uid: account.uid)
            // Disk failure must not leave a signed-out device showing the last account's cached books.
            guard commit({ library in
                for id in ids { library.remove(id) }
            }) else { throw CocoaError(.fileWriteUnknown) }
        }
        try await client.signOutApple(uid: account.uid)
        restoreCursor = nil
        appleAccount = nil
        syncIssues.removeAll()
        indexNeedsRetry = false
        PendingInvites.shared.clear()
        UserDefaults.diaryPreferences.removeObject(forKey: "diary.sharing.nickname")
    }
}

// Only device-local decoration preferences and existing friend IDs survive sign-out.
// This cache contains no photos, notes, names, invite links or Firebase credentials.
struct DiaryLocalPreferences: Codable {
    var people: [String: Int] = [:]
    var papers: [UUID: String] = [:]
    var stars: [UUID: Set<UUID>] = [:]

    static func load(uid: String) -> Self {
        guard let data = UserDefaults.diaryPreferences.data(forKey: "diary.local.\(uid)"),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }

    static func remember(_ books: [DiaryBook], uid: String) throws {
        var values = load(uid: uid)
        for book in books where book.sharing?.userID == uid {
            guard let shared = book.sharing else { continue }
            for (person, id) in shared.people where id > 0 { values.people[person] = id }
            values.papers[book.id] = book.paperID
            values.stars[book.id] = Set(book.picks.map(\.id))
        }
        UserDefaults.diaryPreferences.set(try JSONEncoder().encode(values), forKey: "diary.local.\(uid)")
    }

    func restore(_ book: inout DiaryBook) {
        book.paperID = papers[book.id]
        let picks = stars[book.id] ?? []
        for index in book.photos.indices { book.photos[index].isPick = picks.contains(book.photos[index].id) }
    }
}
