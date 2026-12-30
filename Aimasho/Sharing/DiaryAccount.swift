import Foundation

enum DiaryProfile {
    static func validName(_ input: String) -> String? {
        let name = CompanionDirectory.normalized(input)
        guard (1...CompanionDirectory.nameLimit).contains(name.count), name.utf8.count <= 512,
              name.rangeOfCharacter(from: .newlines) == nil,
              name.unicodeScalars.contains(where: {
                  !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint &&
                      $0.properties.generalCategory != .control
              }) else { return nil }
        return name
    }

    static func cachedName(uid: String) -> String? {
        UserDefaults.diaryPreferences.string(forKey: "diary.profile.\(uid)").flatMap(validName)
    }

    static func cache(_ name: String?, uid: String) {
        UserDefaults.diaryPreferences.set(name, forKey: "diary.profile.\(uid)")
    }

    private static func avatarKey(_ uid: String?) -> String {
        uid.map { "diary.avatar.uid.\($0)" } ?? "diary.avatar.guest"
    }

    private struct CachedAvatar: Codable {
        let avatar: DiaryAvatar?
        let pending: Bool
    }

    static func cachedAvatar(uid: String?) -> (avatar: DiaryAvatar?, pending: Bool) {
        guard let data = UserDefaults.diaryPreferences.data(forKey: avatarKey(uid)),
              let record = try? PropertyListDecoder().decode(CachedAvatar.self, from: data),
              record.avatar?.isValid != false else { return (nil, false) }
        return (record.avatar, record.pending)
    }

    static func cacheAvatar(_ avatar: DiaryAvatar?, uid: String?, pending: Bool) {
        if avatar == nil && !pending { clearAvatar(uid: uid); return }
        let record = CachedAvatar(avatar: avatar, pending: pending)
        UserDefaults.diaryPreferences.set(try? PropertyListEncoder().encode(record), forKey: avatarKey(uid))
    }

    static func clearAvatar(uid: String?) {
        UserDefaults.diaryPreferences.removeObject(forKey: avatarKey(uid))
    }
}

extension DiaryStore {
    // A private guest can pick an icon without creating a Firebase account.
    var avatarOwnerID: String? {
        if let appleAccount { return appleAccount.uid }
        return archive.books.lazy.compactMap { $0.sharing?.userID }.first
    }

    func loadAvatar(linkGuest: Bool = false) {
        avatarGeneration &+= 1
        avatars = [:]
        avatarPending = false
        guard appleAccount?.needsLogin != true else { return }
        let uid = avatarOwnerID
        if linkGuest, let uid, let icon = DiaryProfile.cachedAvatar(uid: nil).avatar {
            DiaryProfile.cacheAvatar(icon, uid: uid, pending: true)
            DiaryProfile.clearAvatar(uid: nil)
        }
        let saved = DiaryProfile.cachedAvatar(uid: uid)
        avatars[0] = saved.avatar
        avatarPending = saved.pending
    }

    func chooseAvatar(_ avatar: DiaryAvatar?, uid: String?) {
        guard uid == avatarOwnerID, appleAccount?.needsLogin != true, avatar?.isValid != false,
              avatars[0] != avatar else { return }
        avatarGeneration &+= 1
        avatars[0] = avatar
        avatarPending = uid != nil
        DiaryProfile.cacheAvatar(avatar, uid: uid, pending: avatarPending)
    }

    /// Reads never replace an unsent choice. Serialize writes even when a view task
    /// is cancelled mid-request, so a slow upload cannot undo a newer selection.
    func refreshAvatars(focus: UUID?) async {
        guard let client = service as? any DiaryAvatarService, let uid = avatarOwnerID,
              appleAccount?.needsLogin != true else { return }
        let generation = avatarGeneration
        if avatarPending, avatarWrite?.generation != generation {
            let previous = avatarWrite?.task
            let choice = avatars[0]
            let write = Task {
                _ = await previous?.value
                defer { if avatarWrite?.generation == generation { avatarWrite = nil } }
                guard generation == avatarGeneration else { return }
                do { try await client.setAvatar(choice, uid: uid) }
                catch { return } // Keep the pending choice for the next refresh.
                guard generation == avatarGeneration else { return }
                DiaryProfile.cacheAvatar(choice, uid: uid, pending: false)
                avatarPending = false
            }
            avatarWrite = (generation, write)
        }
        await avatarWrite?.task.value
        guard !Task.isCancelled, generation == avatarGeneration else { return }
        // Refresh just the open book. On the home screen one lookup can cover
        // the same friends across many books. Their icons stay in memory only.
        var seen = Set<String>()
        for book in visibleArchive.books where focus == nil || book.id == focus {
            guard !Task.isCancelled, generation == avatarGeneration else { return }
            guard let shared = book.sharing, shared.userID == uid, shared.people.count > 1,
                  !Set(shared.people.keys).isSubset(of: seen) else { continue }
            guard let icons = try? await client.avatars(id: book.id, uid: uid) else { continue }
            guard !Task.isCancelled, generation == avatarGeneration,
                  self.book(book.id)?.sharing?.people == shared.people else { return }
            var next = avatars
            for (member, person) in shared.people where seen.insert(member).inserted {
                if person == 0 && avatarPending { continue }
                next[person] = icons[member]
            }
            if next != avatars {
                if next[0] != avatars[0] { DiaryProfile.cacheAvatar(next[0], uid: uid, pending: false) }
                avatars = next
            }
        }
        if !seen.contains(uid), !avatarPending {
            do {
                let remote = try await client.avatar(uid: uid)
                guard !Task.isCancelled, generation == avatarGeneration, remote != avatars[0] else { return }
                DiaryProfile.cacheAvatar(remote, uid: uid, pending: false)
                avatars[0] = remote
            } catch { /* Keep the last local icon offline. */ }
        }
    }

    var profileName: String? {
        guard let account = appleAccount, !account.needsLogin else { return nil }
        return DiaryProfile.cachedName(uid: account.uid)
    }

    func refreshProfile(uid: String) async throws {
        guard let client = appleClient, let account = appleAccount, account.uid == uid, !account.needsLogin
        else { throw DiaryServiceError.authentication }
        let previous = profileName
        let remote = try await client.profileName(uid: uid).flatMap(DiaryProfile.validName)
        try Task.checkCancellation()
        guard appleAccount == account else { throw DiaryServiceError.authentication }
        if let remote, remote != previous, profileName == previous, !accountBusy {
            objectWillChange.send()
            DiaryProfile.cache(remote, uid: uid)
        }
    }

    func saveProfileName(_ input: String, uid: String) async throws {
        guard let client = appleClient, let account = appleAccount, account.uid == uid, !account.needsLogin,
              let name = DiaryProfile.validName(input), !accountBusy else { throw AppleLoginError.busy }
        accountBusy = true
        defer { accountBusy = false }
        try await client.updateProfileName(name, uid: uid)
        guard appleAccount == account else { throw DiaryServiceError.authentication }
        DiaryProfile.cache(name, uid: uid)
    }

    var appleAccountService: FirebaseDiaryService? {
        guard let client = accountService, client.supportsApple else { return nil }
        return client
    }

    var appleClient: FirebaseDiaryService? {
        requiresConsent ? nil : appleAccountService
    }

    var visibleArchive: DiaryArchive {
        let signedOut = requiresConsent || appleAccount?.needsLogin == true
        var visible = archive
        visible.books.removeAll {
            (!Self.showsTestSamples && $0.isSample) || (signedOut && $0.sharing != nil) || isHiddenByBlock($0)
        }
        if !blockedUsers.isEmpty {
            // A pending invitation may still be cached when a block arrives
            // on another device. Omit it from the owner's shelf immediately.
            let blocked = Set(blockedUsers.map(\.uid))
            for index in visible.books.indices {
                guard let pending = visible.books[index].sharing?.pendingInvites else { continue }
                let allowed = pending.filter { !blocked.contains($0.key) }
                visible.books[index].sharing?.pendingInvites = allowed.isEmpty ? nil : allowed
            }
        }
        visible.activeID = visible.current?.id
        return visible
    }

    private var participants: Set<String> {
        Set(archive.books.compactMap { $0.sharing?.userID })
    }

    // A backup can include the books without the device-only Keychain item.
    // Pin the first authentication request to their UID, before any invitation is used.
    func sharedUserID(using service: any DiaryService) async throws -> String {
        let users = participants
        guard users.count <= 1 else { throw DiaryServiceError.authentication }
        return try await service.userID(expectedUID: users.first)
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
                let known = try await client.directory(ids: ids, uid: account.uid)
                if known == ids { indexNeedsRetry = false }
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
        let uid = try await client.authenticateApple(proof, mode: mode)
        bindConsent(to: uid)
        appleAccount = try await client.appleAccount()
    }

    /// Index only shared books. The index does not confer access to an album.
    /// Fetch missing books in small batches, leaving the currently open page in place.
    func restoreAppleBooks() async throws -> Int {
        guard let client = appleClient, !accountBusy, !unreadable else { throw AppleLoginError.busy }
        accountBusy = true
        restoringBooks = true
        defer { restoringBooks = false; accountBusy = false }
        guard let account = try await client.appleAccount(), !account.needsLogin else {
            throw DiaryServiceError.authentication
        }
        let local = try sharedIDs(for: account.uid)
        indexNeedsRetry = true
        let known = try await client.directory(ids: local, uid: account.uid)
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
            } catch DiaryServiceError.forbidden, DiaryServiceError.albumDeleted, DiaryServiceError.blocked {
                restoreCursor = id
                // A stale index entry must never expose a former member's photos.
                continue
            }
        }
        indexNeedsRetry = missing.count > 10
        if !indexNeedsRetry { restoreCursor = nil }
        return restored
    }

    var hasHiddenPendingEdits: Bool {
        archive.books.contains { isHiddenByBlock($0) && $0.hasPendingEdits }
    }

    func disconnectApple() async throws {
        guard let client = appleAccountService, !accountBusy, !unreadable else { throw AppleLoginError.busy }
        accountBusy = true
        defer { accountBusy = false; syncDriver.resume(self) }
        await syncDriver.suspend()
        guard let account = try await client.appleAccount() else { throw DiaryServiceError.authentication }
        let ids = try sharedIDs(for: account.uid)
        var awaitingSync: Bool { archive.books.contains { !isHiddenByBlock($0) && $0.hasPendingEdits } }
        guard !awaitingSync else { throw AppleLoginError.pendingEdits }
        if !ids.isEmpty {
            // Declining new terms must not upload a list of cached books on logout.
            if !requiresConsent { _ = try await client.directory(ids: ids, uid: account.uid) }
            guard try sharedIDs(for: account.uid) == ids, !awaitingSync else {
                throw AppleLoginError.pendingEdits
            }
            try DiaryLocalPreferences.remember(archive.books, uid: account.uid)
            // Signing out must never require reconnecting with a blocked
            // person. Recover only unsent contributions as private drafts.
            let lang = UserDefaults.diaryPreferences.string(forKey: "diary.language")
                .flatMap(Language.init(rawValue:)) ?? .system
            let drafts = archive.books.compactMap { book -> DiaryBook? in
                guard isHiddenByBlock(book), var draft = book.unsentAlbumDraft() else { return nil }
                draft.title = lang("미전송 일기", "未送信の日記", "Unsent diary")
                return draft
            }
            // Disk failure must not leave a signed-out device showing the last account's cached books.
            guard commit({ library in
                for id in ids { library.remove(id) }
                library.books.append(contentsOf: drafts)
                if library.activeID == nil { library.activeID = library.books.first?.id }
            }) else { throw CocoaError(.fileWriteUnknown) }
        }
        #if os(iOS)
        await DiaryNotifications.shared.disconnect()
        #endif
        try await client.signOutApple(uid: account.uid)
        clearConsent()
        DiaryProfile.cache(nil, uid: account.uid)
        DiaryProfile.clearAvatar(uid: account.uid)
        clearBlockCache(uid: account.uid)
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
