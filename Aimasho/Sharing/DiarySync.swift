import Foundation
import ImageIO

private extension PhotoFiles {
    /// Older diaries can reference bundled examples by basename. Restrict that
    /// fallback to plain resource names and normalize them just like an import.
    static func uploadJPEG(_ source: String) throws -> Data {
        if (1...64).contains(source.utf8.count), source.utf8.allSatisfy({ (97...122).contains($0) }),
           let url = Resources.url(source, "jpg") {
            let jpeg = try prepare(Data(contentsOf: url)).jpeg
            guard jpeg.count <= 700_000 else { throw DiaryServiceError.limit }
            return jpeg
        }
        return try sharingJPEG(source)
    }

    static func checkUploads(_ sources: Set<String>) async throws {
        for source in sources {
            try Task.checkCancellation()
            try autoreleasepool {
                let jpeg = try uploadJPEG(source)
                guard jpeg.starts(with: [0xff, 0xd8]), jpeg.suffix(2).elementsEqual([0xff, 0xd9]),
                      let file = CGImageSourceCreateWithData(jpeg as CFData, nil),
                      let properties = CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int,
                      (1...4096).contains(width), (1...4096).contains(height)
                else { throw CocoaError(.fileReadCorruptFile) }
            }
        }
    }
}

extension DiaryArchive {
    /// Use the same verified identities for the picker and the actual send.
    /// A private tag or a pending invitation is not an accepted membership.
    func invitationDirectory(uid: String) -> [Int: (recipient: DiaryRecipient, name: String)] {
        var known: [Int: (recipient: DiaryRecipient, name: String)] = [:]
        var ambiguous = Set<Int>()
        for book in books.sorted(by: { $0.date > $1.date }) where !book.isSample {
            guard let binding = book.sharing, binding.userID == uid, binding.base.id == book.id,
                  binding.people[uid] == 0, binding.base.members.contains(where: { $0.uid == uid }) else { continue }
            for member in binding.base.members where member.uid != uid {
                guard let person = binding.people[member.uid], person > 0 else { continue }
                if let found = known[person] {
                    if found.recipient.uid != member.uid { ambiguous.insert(person) }
                } else {
                    known[person] = (DiaryRecipient(uid: member.uid, sourceID: book.id), member.name)
                }
            }
        }
        for person in ambiguous { known.removeValue(forKey: person) }
        return known
    }

    func invitableFriends(uid: String, excluding: Set<String> = []) -> [Int: String] {
        invitationDirectory(uid: uid).filter { !excluding.contains($0.value.recipient.uid) }.mapValues { $0.name }
    }

    func recipients(for people: [Int], uid: String) throws -> [DiaryRecipient] {
        guard (1...7).contains(people.count) else { throw DiaryServiceError.limit }
        let directory = invitationDirectory(uid: uid)
        let friends = people.compactMap { directory[$0]?.recipient }
        guard Set(friends.map(\.uid)).count == people.count else { throw DiaryServiceError.forbidden }
        return friends
    }
}

extension DiaryStore {
    var sharingAvailable: Bool { service != nil && appleAccount?.needsLogin != true }

    var sharingName: String? {
        if appleAccount != nil { return profileName }
        if let cached = UserDefaults.diaryPreferences.string(forKey: "diary.sharing.nickname"),
           let name = DiaryProfile.validName(cached) { return name }
        guard let uid = avatarOwnerID else { return nil }
        for book in visibleArchive.books {
            if let shared = book.sharing, shared.userID == uid,
               let member = shared.base.members.first(where: { $0.uid == uid }),
               let name = DiaryProfile.validName(member.name) { return name }
        }
        return nil
    }

    func createShared(title: String, date: Date, name: String, people: [Int] = [], id: UUID = UUID(),
                      place: String? = nil) async throws -> UUID {
        guard let service, !unreadable else { throw DiaryServiceError.notConfigured }
        guard DiaryPlace.isValid(place) else { throw DiaryServiceError.invalidRequest }
        let place = DiaryPlace.normalized(place)
        let user = try await sharedUserID(using: service)
        let state: SharedSnapshot
        let friends: [DiaryRecipient]
        if people.isEmpty {
            friends = []
            state = try await service.create(id: id, title: title, date: Int(date.timeIntervalSince1970),
                                             dayZone: TimeZone.current.identifier, name: name, place: place)
        } else {
            guard let client = service as? any DiaryInvitationService else { throw DiaryServiceError.notConfigured }
            guard sharingAvailable, !accountBusy, user == avatarOwnerID else { throw DiaryServiceError.authentication }
            friends = try visibleArchive.recipients(for: people, uid: user)
            state = try await client.create(id: id, title: title, date: Int(date.timeIntervalSince1970),
                                            dayZone: TimeZone.current.identifier, name: name, friends: friends,
                                            uid: user, place: place)
        }
        guard id == state.id, user == state.owner else { throw DiaryServiceError.invalidResponse }
        if try await apply(state, as: user, joining: true) {
            DiaryAnalytics.shared.record(.diaryCreated(shared: true, hasPlace: state.place != nil))
            if !friends.isEmpty {
                rememberPending(id: id, uid: user, recipients: friends.map(\.uid))
                DiaryAnalytics.shared.record(.inviteCreated)
            }
        }
        indexSharedBooks()
        return id
    }

    /// Called only after confirmation. Bind the existing entry to an empty
    /// server baseline so the regular durable sync can upload its contents.
    func enableSharing(_ original: DiaryBook, name: String) async throws {
        guard let service, !unreadable else { throw DiaryServiceError.notConfigured }
        guard sharingAvailable, !accountBusy else { throw DiaryServiceError.authentication }
        guard let name = DiaryProfile.validName(name) else { throw DiaryServiceError.invalidRequest }
        let id = original.id
        let account = appleAccount
        let expectedUID = avatarOwnerID
        func checkCurrent() throws {
            guard sharingAvailable, appleAccount == account, expectedUID == avatarOwnerID,
                  account == nil || profileName == name else { throw DiaryServiceError.authentication }
            guard !unreadable, book(id) == original, original.sharing == nil else { throw DiaryServiceError.conflict }
        }
        try checkCurrent()
        accountBusy = true
        defer {
            accountBusy = false
            if book(id)?.sharing != nil { indexSharedBooks() }
        }
        let uid = try await sharedUserID(using: service)
        guard !uid.isEmpty, expectedUID == nil || expectedUID == uid else { throw DiaryServiceError.authentication }
        let baseline = try original.sharingBaseline(userID: uid, name: name)
        do {
            try await PhotoFiles.checkUploads(Set(original.photos.map(\.source)))
        } catch is CocoaError {
            throw DiaryServiceError.invalidRequest
        }
        try checkCurrent()

        // Create is idempotent and an existing album may have outstanding
        // links even at revision 1. Never adopt one merely because it is empty.
        let preferences = UserDefaults.diaryPreferences
        let retryKey = "diary.sharing.attempt.\(id.uuidString)"
        let prior = preferences.string(forKey: retryKey)
        guard prior == nil || prior == uid else { throw DiaryServiceError.authentication }
        let existing: SharedSnapshot?
        do {
            existing = try await service.read(id: id, revision: nil)
        } catch DiaryServiceError.forbidden {
            // Absent and inaccessible IDs share this response. The server
            // will still reject create if the ID belongs to someone else.
            existing = nil
        }
        try Task.checkCancellation()
        try checkCurrent()
        if let existing {
            guard prior == uid, existing == baseline else { throw DiaryServiceError.conflict }
            if let client = service as? any DiaryInvitationService,
               !(try await client.pending(id: id, uid: uid)).isEmpty { throw DiaryServiceError.conflict }
        } else {
            preferences.set(uid, forKey: retryKey)
            let state = try await service.create(id: id, title: baseline.title, date: baseline.date,
                                                 dayZone: baseline.dayZone, name: name, place: baseline.place)
            guard state == baseline else { throw DiaryServiceError.conflict }
        }
        try checkCurrent()
        guard let index = archive.books.firstIndex(where: { $0.id == id }) else { throw DiaryServiceError.conflict }
        var shared = original
        shared.date = Date(timeIntervalSince1970: TimeInterval(baseline.date))
        shared.dayZone = baseline.dayZone
        shared.place = baseline.place
        // Private companion tags are neither authors nor invitations.
        shared.people = [0]
        shared.sharing = SharedBinding(base: baseline, userID: uid, people: [uid: 0])
        guard commit({ $0.books[index] = shared }) else { throw CocoaError(.fileWriteUnknown) }
        preferences.removeObject(forKey: retryKey)
    }

    func inviteFriends(id: UUID, people: [Int]) async throws -> [String] {
        guard let client = service as? any DiaryInvitationService, !unreadable else { throw DiaryServiceError.notConfigured }
        guard let shared = book(id)?.sharing, shared.isOwner, shared.base.id == id else { throw DiaryServiceError.forbidden }
        guard sharingAvailable, !accountBusy, avatarOwnerID == shared.userID else { throw DiaryServiceError.authentication }
        let uid = try await sharedUserID(using: client)
        guard sharingAvailable, !accountBusy, uid == shared.userID, avatarOwnerID == uid,
              let current = book(id)?.sharing, current.userID == uid, current.isOwner else {
            throw DiaryServiceError.authentication
        }
        let friends = try visibleArchive.recipients(for: people, uid: uid)
        let members = Set(current.base.members.map(\.uid))
        guard friends.allSatisfy({ !members.contains($0.uid) }) else { throw DiaryServiceError.forbidden }
        guard members.count + friends.count <= 8 else { throw DiaryServiceError.limit }
        // The server reserves seats and returns the full list, including earlier invitations.
        let pending = try await client.inviteFriends(id: id, uid: uid, friends: friends)
        guard sharingAvailable, avatarOwnerID == uid, book(id)?.sharing?.userID == uid else {
            throw DiaryServiceError.authentication
        }
        rememberPending(id: id, uid: uid, recipients: pending)
        if friends.contains(where: { pending.contains($0.uid) && current.pendingInvites?[$0.uid] == nil }) {
            DiaryAnalytics.shared.record(.inviteCreated)
        }
        return pending
    }

    func respond(to invitation: DiaryInvitation, uid: String, acceptingAs name: String?) async throws {
        guard let client = service as? any DiaryInvitationService, !unreadable else { throw DiaryServiceError.notConfigured }
        guard sharingAvailable, !accountBusy, uid == avatarOwnerID,
              try await sharedUserID(using: client) == uid else { throw DiaryServiceError.authentication }
        if let name {
            guard DiaryProfile.validName(name) != nil else { throw DiaryServiceError.invalidRequest }
            let state = try await client.accept(id: invitation.id, name: name, uid: uid)
            guard state.id == invitation.id, avatarOwnerID == uid else { throw DiaryServiceError.invalidResponse }
            if try await apply(state, as: uid, joining: true) {
                DiaryAnalytics.shared.record(.diaryJoined)
            }
            indexSharedBooks()
        } else {
            try await client.decline(id: invitation.id, uid: uid)
        }
    }

    func inviteShared(id: UUID) async throws -> DiaryInvite {
        guard let service else { throw DiaryServiceError.notConfigured }
        guard let shared = book(id)?.sharing, shared.isOwner,
              try await service.userID(expectedUID: shared.userID) == shared.userID else { throw DiaryServiceError.forbidden }
        return try await service.invite(id: id)
    }

    func previewShared(token: String) async throws -> DiaryPreview {
        guard let service, !unreadable else { throw DiaryServiceError.notConfigured }
        guard let parsed = DiaryLink.token(from: token) else { throw DiaryServiceError.invalidInvite }
        _ = try await sharedUserID(using: service)
        return try await service.preview(token: parsed)
    }

    func openShared(id: UUID, activityUID expected: String? = nil) async throws {
        try Task.checkCancellation()
        guard let service, !unreadable else { throw DiaryServiceError.notConfigured }
        let user = try await sharedUserID(using: service)
        if let expected, expected != user || expected != activityUID { throw DiaryServiceError.authentication }
        let state = try await service.read(id: id, revision: nil)
        try Task.checkCancellation()
        guard state.id == id else { throw DiaryServiceError.invalidResponse }
        // Loading a notification should never select the book underneath its sheet.
        // Only the root may navigate, after dismissal and a fresh account check.
        try await apply(state, as: user, joining: true, activate: expected == nil, activityUID: expected)
        indexSharedBooks()
    }

    func joinShared(token: String, name: String) async throws -> UUID {
        guard let service, !unreadable else { throw DiaryServiceError.notConfigured }
        guard let parsed = DiaryLink.token(from: token) else { throw DiaryServiceError.invalidInvite }
        let user = try await sharedUserID(using: service)
        let state = try await service.join(token: parsed, name: name)
        if try await apply(state, as: user, joining: true), state.owner != user {
            DiaryAnalytics.shared.record(.diaryJoined)
        }
        indexSharedBooks()
        return state.id
    }

    func book(_ id: UUID) -> DiaryBook? {
        archive.books.first { $0.id == id && !isHiddenByBlock($0) }
    }

    private func ownedAlbum(_ original: DiaryBook) throws -> (any DiaryAlbumService, SharedBinding) {
        guard !unreadable, let client = service as? any DiaryAlbumService else { throw DiaryServiceError.notConfigured }
        guard let shared = book(original.id)?.sharing, shared.isOwner, shared.base.id == original.id else {
            throw DiaryServiceError.forbidden
        }
        guard !accountBusy, appleAccount?.needsLogin != true,
              appleAccount == nil || appleAccount?.uid == shared.userID else { throw DiaryServiceError.authentication }
        guard original.sharing?.base == shared.base, original.sharing?.userID == shared.userID else {
            throw DiaryServiceError.conflict
        }
        return (client, shared)
    }

    private func writeAlbum<T>(_ shared: SharedBinding, using client: any DiaryAlbumService,
                               change: () async throws -> T) async throws -> T {
        let id = shared.base.id
        do {
            do { return try await change() }
            catch DiaryServiceError.conflict {
                // An album opened from the library may have no active listener.
                // Refresh it, but never replay an edit or a delete on a newer version.
                guard try await client.userID(expectedUID: shared.userID) == shared.userID else {
                    throw DiaryServiceError.authentication
                }
                let latest = try await client.read(id: id, revision: nil)
                guard latest.id == id else { throw DiaryServiceError.invalidResponse }
                try await apply(latest, as: shared.userID)
                throw DiaryServiceError.conflict
            }
        } catch DiaryServiceError.albumDeleted {
            try removeDeletedAlbum(id, uid: shared.userID)
            throw DiaryServiceError.albumDeleted
        }
    }

    func updateSharedAlbum(_ original: DiaryBook, title: String, date: Date, place: String? = nil) async throws {
        let (client, shared) = try ownedAlbum(original)
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(name.count), name.utf8.count <= 512, DiaryPlace.isValid(place),
              let seconds = Int(exactly: try original.albumDate(on: date).timeIntervalSince1970),
              (-62_135_596_800...253_402_300_799).contains(seconds) else { throw DiaryServiceError.invalidRequest }
        var expected = shared.base
        let nextPlace = place == nil ? expected.place : DiaryPlace.normalized(place)
        if name == expected.title, seconds == expected.date, nextPlace == expected.place { return }
        guard expected.revision < Int.max else { throw DiaryServiceError.invalidResponse }
        // Omitting the field preserves it. Only an explicit empty string clears it.
        let placeChange = nextPlace == expected.place ? nil : (nextPlace ?? "")
        expected.title = name
        expected.date = seconds
        expected.place = nextPlace
        expected.revision += 1
        let result = try await writeAlbum(shared, using: client) {
            try await client.updateAlbum(id: original.id, revision: shared.base.revision, title: name,
                                         date: seconds, dayZone: expected.dayZone, uid: shared.userID, place: placeChange)
        }
        // A metadata response must never add or remove photos, notes or members.
        guard result == expected else { throw DiaryServiceError.invalidResponse }
        guard let latest = book(original.id)?.sharing, latest.userID == shared.userID else {
            throw DiaryServiceError.forbidden
        }
        if latest.base.revision >= result.revision {
            // The live read may have delivered our own change first.
            guard latest.base.title == name, latest.base.date == seconds, latest.base.dayZone == result.dayZone,
                  latest.base.place == result.place else {
                throw DiaryServiceError.conflict
            }
        } else {
            // Preserve pending edits and acknowledgements while updating metadata.
            guard commit({ archive in
                guard let i = archive.books.firstIndex(where: { $0.id == original.id }) else { return }
                archive.books[i].title = name
                archive.books[i].date = Date(timeIntervalSince1970: TimeInterval(seconds))
                archive.books[i].place = result.place
                archive.books[i].sharing?.base = result
            }) else { throw CocoaError(.fileWriteUnknown) }
            CompanionDirectory.remember(archive.joinedFriends)
        }
        if placeChange != nil { DiaryAnalytics.shared.record(.placeChanged(shared: true, hasPlace: result.place != nil)) }
    }

    func deleteSharedAlbum(_ original: DiaryBook) async throws {
        let (client, shared) = try ownedAlbum(original)
        guard !original.hasPendingEdits, book(original.id)?.hasPendingEdits == false else { throw DiaryServiceError.conflict }
        try await writeAlbum(shared, using: client) {
            try await client.deleteAlbum(id: original.id, revision: shared.base.revision, uid: shared.userID)
        }
        try removeDeletedAlbum(original.id, uid: shared.userID)
    }

    private func removeDeletedAlbum(_ id: UUID, uid: String) throws {
        guard let current = book(id), current.sharing?.userID == uid else { return }
        let draft = current.unsentAlbumDraft()
        guard commit({ archive in
            let wasActive = archive.activeID == id
            archive.remove(id)
            if let draft {
                if wasActive { archive.insert(draft) }
                else { archive.books.append(draft) }
            }
        }) else { throw CocoaError(.fileWriteUnknown) }
        if invitationBookID == id { invitationBookID = nil }
        syncIssues[id] = nil
        CompanionDirectory.remember(archive.joinedFriends)
    }

    /// Persisted snapshots are the baseline for edits. A relaunch can resume without a separate upload queue.
    func syncOnce(id: UUID, wait: Bool = false) async throws {
        guard let service else { throw DiaryServiceError.notConfigured }
        // Older archives may contain books from more than one guest account.
        guard let expected = book(id)?.sharing?.userID else { throw DiaryServiceError.forbidden }
        let user = try await service.userID(expectedUID: expected)
        guard let book = book(id), let shared = book.sharing,
              user == shared.userID else { throw DiaryServiceError.forbidden }
        do {
            try await synchronize(book, shared: shared, using: service, wait: wait)
        } catch DiaryServiceError.blocked {
            // Another device blocked a member. A stale snapshot might not even
            // include that person yet. Keep local edits and stop the listener.
            guard avatarOwnerID == shared.userID else { return }
            if !isHiddenByBlock(book) {
                rememberBlockedDiary(id, uid: shared.userID)
                try? await refreshBlockedUsers()
            }
        } catch DiaryServiceError.albumDeleted {
            try removeDeletedAlbum(id, uid: user)
        }
    }

    private func synchronize(_ book: DiaryBook, shared: SharedBinding, using service: any DiaryService, wait: Bool) async throws {
        let id = book.id
        let state: SharedSnapshot
        var edit = shared.needsRead ? nil : book.nextSharedEdit
        switch edit {
        case .add(let photo):
            let bytes = try await Task.detached(priority: .utility) { try PhotoFiles.uploadJPEG(photo.source) }.value
            guard self.book(id)?.photos.contains(where: { $0.id == photo.id }) == true else { return }
            state = try await service.add(id: id, photoID: photo.id, minute: photo.minute, jpeg: bytes,
                                          place: photo.place, dayOffset: photo.dayOffset)
        case .remove(let photoID):
            state = try await service.remove(id: id, photoID: photoID)
        case .retime(let photoID, let minute, let place, let dayOffset):
            try recordSubmission(id: id) {
                $0.submittedRetime = SharedPhoto(id: photoID, minute: minute, uid: shared.userID, place: place,
                                                  dayOffset: dayOffset)
            }
            state = try await service.retime(id: id, photoID: photoID, minute: minute, place: place,
                                             dayOffset: dayOffset)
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

    /// Returns true only for a newly inserted diary, including when two requests race.
    @discardableResult
    func apply(_ state: SharedSnapshot, as user: String, joining: Bool = false, activate: Bool = true,
               acknowledging edit: SharedEdit? = nil, activityUID expected: String? = nil) async throws -> Bool {
        guard let service, state.members.contains(where: { $0.uid == user }),
              state.members.count <= 8, state.photos.count <= 200 else { throw DiaryServiceError.invalidResponse }
        // A delayed join may still contain a shorter membership list. Never
        // replace a hidden book or its pending edits with that old response.
        func checkVisibility() throws {
            guard !isBlocked(state, uid: user),
                  !archive.books.contains(where: { $0.id == state.id && isHiddenByBlock($0) }) else {
                throw DiaryServiceError.blocked
            }
        }
        try checkVisibility()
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
            if expected != nil { try Task.checkCancellation() }
            let bytes = try await service.image(id: state.id, photoID: photo.id)
            guard bytes.count <= 700_000 else { throw DiaryServiceError.invalidResponse }
            files[photo.id] = try await Task.detached(priority: .utility) {
                try PhotoFiles.write(PhotoFiles.prepare(bytes))
            }.value
        }
        if let expected {
            try Task.checkCancellation()
            guard user == expected, expected == activityUID else { throw DiaryServiceError.authentication }
        }
        // Re-read after awaits to keep any shots or decorations added during download.
        try checkVisibility()
        let local = book(state.id)
        guard joining || local != nil else { return false }
        if (local?.sharing?.base.revision ?? -1) > state.revision { return false }
        let mapping = try memberIDs(state.members, user: user)
        var merged = try DiaryBook.reconciled(state, userID: user, people: mapping, sources: files,
                                              local: local, acknowledging: edit)
        if local == nil { DiaryLocalPreferences.load(uid: user).restore(&merged) }
        if merged == local && !joining { return false }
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
        if local?.sharing?.base.members != state.members || local?.sharing?.base.date != state.date {
            CompanionDirectory.remember(archive.joinedFriends)
        }
        return local == nil
    }

    /// UIDs, never a matching display name, connect the same friend across outings.
    private func memberIDs(_ members: [SharedMember], user: String) throws -> [String: Int] {
        var result = [user: 0]
        var known = DiaryLocalPreferences.load(uid: user).people
        var invited: [String: Int] = [:]
        var reserved = CompanionDirectory.reservedIDs.union(known.values)
        for book in archive.books {
            reserved.formUnion(book.people)
            if let binding = book.sharing, binding.userID == user {
                if binding.isOwner, let pending = binding.pendingInvites {
                    reserved.formUnion(pending.values.map(\.person))
                    invited.merge(pending.mapValues(\.person)) { _, current in current }
                }
                known.merge(binding.people) { _, current in current }
            }
        }
        // An accepted membership always wins over a cached invitation hint.
        known.merge(invited) { current, _ in current }
        var last = max(3, reserved.max() ?? 3)
        for member in members where member.uid != user {
            guard !CompanionDirectory.normalized(member.name).isEmpty,
                  result[member.uid] == nil else { throw DiaryServiceError.invalidResponse }
            if let id = known[member.uid], id > 0, !result.values.contains(id) {
                result[member.uid] = id
            } else {
                guard last < Int.max else { throw DiaryServiceError.invalidResponse }
                last += 1
                result[member.uid] = last
            }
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

    func refreshAfterUnblocking(_ ids: Set<UUID>, store: DiaryStore) {
        for id in ids where store.book(id) != nil {
            retryAfter[id] = nil
            if !refresh.contains(id) { refresh.append(id) }
        }
        wake(store)
    }
    private var worker: Task<Void, Never>?
    private var retryAfter: [UUID: Date] = [:]
    private var refresh: [UUID] = []
    private var delay: Task<Void, Never>?

    func observe(_ store: DiaryStore, foreground: Bool, focus: UUID?) {
        if foreground && !self.foreground {
            refresh = store.visibleArchive.books.filter { $0.sharing != nil }.prefix(6).map(\.id)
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
                let books = store.visibleArchive.books.filter { $0.sharing != nil }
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
