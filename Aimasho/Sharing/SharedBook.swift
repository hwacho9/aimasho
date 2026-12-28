import Foundation

/// Persist the last server version alongside the local diary so unsent edits survive a relaunch.
struct SharedBinding: Codable, Equatable {
    var base: SharedSnapshot
    var userID: String
    var people: [String: Int]
    // Resolve interrupted requests before sending a later edit to the same page or photo.
    var submittedScene: SharedScene?
    var submittedRetime: SharedPhoto?
    // Owner's local shelf hints only. Never add a pending invitation to
    // base.members, the participant map, or any outgoing diary edit.
    struct PendingFriend: Codable, Equatable {
        let person: Int
        let expiresAt: Date
    }
    var pendingInvites: [String: PendingFriend]?

    var pendingPeople: [Int] {
        guard isOwner, let pendingInvites else { return [] }
        let now = Date()
        return pendingInvites.compactMap { uid, friend in
            guard friend.expiresAt > now, people[uid] == nil else { return nil }
            return friend.person
        }.sorted()
    }

    var needsRead: Bool { submittedScene != nil || submittedRetime != nil }

    var isOwner: Bool { base.owner == userID }
}

extension SharedBinding {
    func displayName(for person: Int) -> String? {
        base.members.first { people[$0.uid] == person }?.name
    }
}

extension DiaryBook {
    /// The picker supplies a day in this device's time zone. Preserve the outing's
    /// wall clock and zone, including an ambiguous instant on a fall-back day.
    func albumDate(on selected: Date) throws -> Date {
        let device = Calendar(identifier: .gregorian)
        var origin = device
        if let dayZone {
            guard let zone = TimeZone(identifier: dayZone) else { throw DiaryServiceError.invalidRequest }
            origin.timeZone = zone
        }
        let target = device.dateComponents([.year, .month, .day], from: selected)
        if target == origin.dateComponents([.year, .month, .day], from: date) { return date }
        var components = origin.dateComponents([.hour, .minute, .second], from: date)
        components.year = target.year
        components.month = target.month
        components.day = target.day
        guard let result = origin.date(from: components),
              origin.dateComponents([.year, .month, .day], from: result) == target else {
            throw DiaryServiceError.invalidRequest
        }
        return result
    }

    func participantName(_ person: Int, lang: Language) -> String {
        guard person != 0, let sharing else { return lang.name(person) }
        return sharing.displayName(for: person) ?? lang("참여자", "参加者", "Member")
    }
}

extension DiaryArchive {
    /// Only accepted memberships in the visible archive count as friends.
    /// The most recent diary supplies the shelf label, each page keeps its own names.
    var joinedFriends: [Int: String] {
        var result: [Int: String] = [:]
        for book in books.sorted(by: { $0.date > $1.date }) where !book.isSample {
            guard let sharing = book.sharing else { continue }
            for member in sharing.base.members where member.uid != sharing.userID {
                guard let id = sharing.people[member.uid], id > 0, result[id] == nil else { continue }
                result[id] = member.name
            }
        }
        return result
    }
}

enum SharedEdit: Equatable {
    case add(DiaryPhoto)
    case remove(UUID)
    // A missing place preserves the server value. An empty string clears it.
    // A missing offset preserves the date. Zero moves the photo back to the album day.
    case retime(UUID, Int, place: String? = nil, dayOffset: Int? = nil)
    case edit(SharedScene)
}

private func validSharedPlace(_ value: String?) -> Bool {
    DiaryPlace.isValid(value) && DiaryPlace.normalized(value) == value
}

private func validPagePlaces(_ places: [Int: String]?, count: Int = 50) -> Bool {
    (places ?? [:]).allSatisfy { (0..<count).contains($0.key) && validSharedPlace($0.value) }
}

extension DiaryBook {
    var hasPendingEdits: Bool { sharing?.needsRead == true || nextSharedEdit != nil }

    /// A private diary has no server limits. Check every pending edit before
    /// creating anything, since an unsupported edit would block later uploads.
    func sharingBaseline(userID: String, name: String) throws -> SharedSnapshot {
        guard !isSample, sharing == nil, people.contains(0), creditedPeople.isSubset(of: [0]) else {
            throw DiaryServiceError.forbidden
        }
        func validText(_ value: String, _ limit: Int) -> Bool {
            value == value.trimmingCharacters(in: .whitespacesAndNewlines) &&
                value.count <= limit && value.utf8.count <= 512
        }
        let zone = dayZone ?? TimeZone.current.identifier
        // Completed plans contain private data that shared diaries cannot restore.
        guard plan == nil, pendingPhotoRemovals?.isEmpty != false,
              !title.isEmpty, validText(title, 60), DiaryPlace.isValid(place),
              let seconds = Int(exactly: date.timeIntervalSince1970.rounded(.down)),
              (-62_135_596_800...253_402_300_799).contains(seconds),
              TimeZone(identifier: zone) != nil,
              zone.range(of: #"^[A-Za-z_][-A-Za-z_0-9+/]{0,95}$"#, options: .regularExpression) != nil
        else { throw DiaryServiceError.invalidRequest }
        guard photos.count <= 200 else { throw DiaryServiceError.limit }
        guard Set(photos.map(\.id)).count == photos.count,
              photos.allSatisfy({ (0..<1440).contains($0.minute) && DiaryTimeline.isValid(dayOffset: $0.dayOffset)
                  && validSharedPlace($0.place) })
        else { throw DiaryServiceError.invalidRequest }

        let empty = SharedSnapshot(id: id, title: title, date: seconds, dayZone: zone, owner: userID, revision: 1,
                                   members: [SharedMember(uid: userID, name: name)], photos: [], scenes: [],
                                   place: DiaryPlace.normalized(place))
        var projected = empty
        projected.photos = photos.map {
            SharedPhoto(id: $0.id, minute: $0.minute, uid: userID, place: $0.place, dayOffset: $0.dayOffset)
        }
        for (hour, scene) in scenes {
            guard scene.notes.count <= 32, scene.stickers.count <= 32 else { throw DiaryServiceError.limit }
            guard DiaryTimeline.isValid(dayOffset: DiaryTimeline.dayOffset(for: hour)), validText(scene.title, 60),
                  validPagePlaces(scene.pagePlaces, count: pageCount(at: hour)),
                  Set(scene.notes.map(\.id)).count == scene.notes.count,
                  Set(scene.stickers.map(\.id)).count == scene.stickers.count,
                  scene.stickers.allSatisfy({
                      DiarySticker.kinds.contains($0.kind) && (0...1).contains($0.x) && (0...1).contains($0.y)
                  }) else { throw DiaryServiceError.invalidRequest }
            for note in scene.notes {
                guard !note.body.isEmpty, validText(note.body, 56), (0..<50).contains(note.page ?? 0),
                      (note.x == nil) == (note.y == nil), (0...1).contains(note.x ?? 0),
                      (0...1).contains(note.y ?? 0) else { throw DiaryServiceError.invalidRequest }
            }
            if let order = scene.photoOrder {
                let ids = Set(pictures(at: hour).map(\.id))
                guard order.count >= 2, Set(order).count == order.count, order.allSatisfy(ids.contains)
                else { throw DiaryServiceError.invalidRequest }
            }
            let base = empty.scene(at: hour)
            projected.scenes.append(base.applying(scene, since: base, userID: userID))
        }
        projected.revision += photos.count + scenes.count
        guard try JSONEncoder().encode(projected).count <= 800_000 else { throw DiaryServiceError.limit }
        return empty
    }

    /// An owner may delete a diary while a peer is offline. Recover only local
    /// additions or changes, with a new private ID and no shared membership.
    func unsentAlbumDraft() -> DiaryBook? {
        guard let shared = sharing, hasPendingEdits else { return nil }
        var draft = DiaryBook(title: title, date: date, people: [0], paperID: paperID, dayZone: dayZone)
        draft.photos = photos.filter { photo in
            photo.person == 0 && !shared.base.photos.contains {
                $0.id == photo.id && $0.minute == photo.minute && ($0.dayOffset ?? 0) == (photo.dayOffset ?? 0)
                    && $0.place == photo.place
            }
        }
        for (hour, scene) in scenes {
            let base = shared.base.scene(at: hour)
            let notes = scene.notes.filter { note in
                note.person == 0 && !base.notes.contains(SharedNote(id: note.id, uid: shared.userID, body: note.body,
                                                                  x: note.x, y: note.y, page: note.page))
            }
            let stickers = scene.stickers.filter { !base.stickers.contains($0) }
            let recovered = Set(draft.pictures(at: hour).map(\.id))
            // Removing a page can move a peer's place to another index. Recover
            // only new names, never a shifted copy of the deleted album's data.
            let known = Set((base.pagePlaces ?? [:]).values)
            let changed = (scene.pagePlaces ?? [:]).filter { !known.contains($0.value) }
            let count = draft.pageCount(at: hour)
            var places = changed.filter { (0..<count).contains($0.key) }
            if recovered.isEmpty, places.isEmpty, let first = changed.keys.min() {
                places[0] = changed[first]
            }
            draft.edit(hour, restoring: true) {
                $0 = DiaryScene(title: scene.title == base.title ? "" : scene.title, notes: notes,
                                stickers: stickers, photoOrder: scene.photoOrder, pagePlaces: places)
                $0.prunePhotoOrder(to: recovered)
            }
        }
        return draft.photos.isEmpty && draft.scenes.isEmpty ? nil : draft
    }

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
            guard old.uid == sharing.userID else { continue }
            let place = photo.place == old.place ? nil : (photo.place ?? "")
            let offset = photo.dayOffset ?? 0
            let dayChanged = (old.dayOffset ?? 0) != offset
            if old.minute != photo.minute || dayChanged || place != nil {
                return .retime(photo.id, photo.minute, place: place, dayOffset: dayChanged ? offset : nil)
            }
        }
        for hour in Set(base.scenes.map(\.hourKey)).union(scenes.keys).sorted() {
            let old = base.scene(at: hour)
            var desired = old.applying(scene(at: hour), since: old, userID: sharing.userID)
            if desired != old {
                // Omission means "unchanged" for clients predating page places.
                if desired.pagePlaces == nil, old.pagePlaces != nil { desired.pagePlaces = [:] }
                return .edit(desired)
            }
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
        guard validSharedPlace(snapshot.place),
              members.count == snapshot.members.count, members.contains(snapshot.owner),
              mapping[userID] == 0, Set(mapping.values).count == members.count,
              mapping.values.allSatisfy({ $0 >= 0 }),
              Set(snapshot.photos.map(\.id)).count == snapshot.photos.count,
              snapshot.scenes.allSatisfy({ (0..<24).contains($0.hour) && DiaryTimeline.isValid(dayOffset: $0.dayOffset) }),
              Set(snapshot.scenes.map(\.hourKey)).count == snapshot.scenes.count else {
            throw DiaryServiceError.invalidResponse
        }

        // A write may finish after another local edit. Compare against what we sent, so that
        // an undo or a second edit made while the request was running is still pending.
        var previous = local?.sharing?.base
        var removed = local?.pendingPhotoRemovals ?? []
        switch sent {
        case .add(let photo):
            // A retried upload keeps the first successful minute and place. Later
            // changes still need a separate metadata update.
            let stored = snapshot.photos.first { $0.id == photo.id }
            previous?.photos.append(stored ?? SharedPhoto(id: photo.id, minute: photo.minute, uid: userID,
                                                           place: photo.place, dayOffset: photo.dayOffset))
        case .remove(let id):
            previous?.photos.removeAll { $0.id == id }
            removed.remove(id)
        case .retime(let id, let minute, let place, let dayOffset):
            if let index = previous?.photos.firstIndex(where: { $0.id == id }) {
                previous?.photos[index].minute = minute
                if let place { previous?.photos[index].place = DiaryPlace.normalized(place) }
                if let dayOffset { previous?.photos[index].dayOffset = dayOffset }
            }
        case .edit(let scene):
            previous?.scenes.removeAll { $0.hourKey == scene.hourKey }
            previous?.scenes.append(scene)
        case nil:
            // After a lost response, a local undo can look identical to the old baseline.
            // Use the submitted values for fields the server actually accepted.
            if let attempted = local?.sharing?.submittedScene, var old = previous?.scene(at: attempted.hourKey) {
                let remote = snapshot.scene(at: attempted.hourKey)
                if remote.title == attempted.title { old.title = attempted.title }
                if remote.photoOrder == attempted.photoOrder { old.photoOrder = attempted.photoOrder }
                old.pagePlaces = old.mergingPlaces(attempted.pagePlaces, since: old, confirmedBy: remote)
                old.notes = old.notes.confirming(attempted.notes, against: remote.notes)
                old.stickers = old.stickers.confirming(attempted.stickers, against: remote.stickers)
                previous?.scenes.removeAll { $0.hourKey == old.hourKey }
                previous?.scenes.append(old)
            }
            if let proposed = local?.sharing?.submittedRetime,
               let remote = snapshot.photos.first(where: { $0.id == proposed.id && $0.uid == proposed.uid }),
               let index = previous?.photos.firstIndex(where: { $0.id == proposed.id }) {
                if remote.minute == proposed.minute { previous?.photos[index].minute = remote.minute }
                if let requested = proposed.dayOffset, (remote.dayOffset ?? 0) == requested {
                    previous?.photos[index].dayOffset = remote.dayOffset
                }
                if let place = proposed.place, remote.place == DiaryPlace.normalized(place) {
                    previous?.photos[index].place = remote.place
                }
            }
        }

        var binding = SharedBinding(base: snapshot, userID: userID, people: mapping)
        if binding.isOwner, let pending = local?.sharing?.pendingInvites {
            let active = pending.filter { !members.contains($0.key) && $0.value.expiresAt > Date() }
            if !active.isEmpty { binding.pendingInvites = active }
        }
        var book = DiaryBook(id: snapshot.id, title: snapshot.title,
                             date: Date(timeIntervalSince1970: TimeInterval(snapshot.date)),
                             people: mapping.values.sorted(), place: snapshot.place,
                             paperID: local?.paperID, dayZone: snapshot.dayZone)
        // An edited legacy example can still carry local caption translations.
        // Never send them to other members or attach them to replacement text.
        if local?.title == book.title { book.japanese = local?.japanese }
        book.sharing = binding
        book.pendingPhotoRemovals = removed.isEmpty ? nil : removed
        book.photos = try binding.mergedPhotos(previous: previous?.photos ?? [], local: local?.photos ?? [],
                                               sources: sources, removed: removed)
        for hour in Set(snapshot.scenes.map(\.hourKey)).union(local?.scenes.keys.map { $0 } ?? []) {
            guard DiaryTimeline.isValid(dayOffset: DiaryTimeline.dayOffset(for: hour)) else {
                throw DiaryServiceError.invalidResponse
            }
            var scene = snapshot.scene(at: hour)
            guard validPagePlaces(scene.pagePlaces),
                  Set(scene.notes.map(\.id)).count == scene.notes.count,
                  Set(scene.stickers.map(\.id)).count == scene.stickers.count else {
                throw DiaryServiceError.invalidResponse
            }
            if let order = scene.photoOrder {
                let ids = Set(snapshot.photos.filter { $0.hourKey == hour }.map(\.id))
                guard (2...200).contains(order.count), Set(order).count == order.count,
                      order.allSatisfy(ids.contains) else { throw DiaryServiceError.invalidResponse }
            }
            if let previous, let local {
                scene = scene.applying(local.scene(at: hour), since: previous.scene(at: hour), userID: userID)
            }
            let notes = try scene.notes.map { note in
                guard let person = mapping[note.uid] else { throw DiaryServiceError.invalidResponse }
                let caption = local?.scenes[hour]?.notes.first { $0.id == note.id && $0.body == note.body }?.japanese
                return DiaryNote(id: note.id, person: person, body: note.body, japanese: caption,
                                 x: note.x, y: note.y, page: note.page)
            }
            // Either peer may have removed or retimed a shot while the layout was pending.
            let visible = Set(book.pictures(at: hour).map(\.id))
            let count = book.pageCount(at: hour)
            let places = scene.pagePlaces?.filter { (0..<count).contains($0.key) }
            book.edit(hour, restoring: true) {
                $0 = DiaryScene(title: scene.title, notes: notes, stickers: scene.stickers, photoOrder: scene.photoOrder,
                                pagePlaces: places)
                if local?.scenes[hour]?.title == scene.title { $0.japanese = local?.scenes[hour]?.japanese }
                $0.prunePhotoOrder(to: visible)
            }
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
                  DiaryTimeline.isValid(dayOffset: remote.dayOffset), validSharedPlace(remote.place),
                  old == nil || old?.uid == remote.uid, copy == nil || copy?.person == person else {
                throw DiaryServiceError.invalidResponse
            }
            if person == 0, removed.contains(id) || (old != nil && copy == nil) { continue }
            guard let source = copy?.source ?? sources[id] else { throw DiaryServiceError.invalidResponse }
            var minute = remote.minute
            var dayOffset = remote.dayOffset
            var place = remote.place
            if person == 0, let copy, copy.minute != old?.minute { minute = copy.minute }
            if person == 0, let copy, old == nil || (copy.dayOffset ?? 0) != (old?.dayOffset ?? 0) {
                dayOffset = copy.dayOffset
            }
            if person == 0, let copy, old == nil || copy.place != old?.place { place = copy.place }
            photos.append(DiaryPhoto(id: id, source: source, minute: minute, person: person,
                                     isPick: copy?.isPick == true, place: place, dayOffset: dayOffset))
        }
        // Missing from both versions means a new local shot. Missing only from the newest
        // version means the photographer deleted it, even if somebody starred their copy.
        let remoteIDs = Set(base.photos.map(\.id))
        photos += local.filter {
            $0.person == 0 && before[$0.id] == nil && !remoteIDs.contains($0.id) && !removed.contains($0.id)
        }
        return photos.sorted { $0.timelineMinute < $1.timelineMinute }
    }
}

private extension SharedSnapshot {
    func scene(at hour: Int) -> SharedScene {
        let offset = DiaryTimeline.dayOffset(for: hour)
        var scene = scenes.first { $0.hourKey == hour } ?? SharedScene(
            hour: DiaryTimeline.clockHour(hour), title: "", notes: [], stickers: [], dayOffset: offset == 0 ? nil : offset
        )
        if scene.pagePlaces?.isEmpty == true { scene.pagePlaces = nil }
        return scene
    }
}

private extension SharedScene {
    // Preserve another member's edits to other sheets of this same hour.
    // For an interrupted write, confirm only the pages that reached the server.
    func mergingPlaces(_ desired: [Int: String]?, since base: SharedScene,
                       confirmedBy remote: SharedScene? = nil) -> [Int: String]? {
        let local = desired ?? [:]
        let prior = base.pagePlaces ?? [:]
        var result = pagePlaces ?? [:]
        for page in Set(local.keys).union(prior.keys) where local[page] != prior[page] {
            if let remote, remote.pagePlaces?[page] != local[page] { continue }
            result[page] = local[page]
        }
        return result.isEmpty ? nil : result
    }

    /// Members decorate the same page, but only the author can change their own note.
    func applying(_ local: DiaryScene, since base: SharedScene, userID: String) -> SharedScene {
        let own = local.notes.filter { $0.person == 0 }.map { SharedNote(id: $0.id, uid: userID, body: $0.body, x: $0.x, y: $0.y, page: $0.page) }
        // A deletion or retime alone must keep another member's new arrangement.
        var order = photoOrder
        if let requested = local.photoOrder, requested != base.photoOrder {
            let kept = Set(requested)
            if requested != base.photoOrder?.filter(kept.contains) { order = requested }
        }
        return SharedScene(
            hour: hour, title: local.title == base.title ? title : local.title,
            notes: merge(notes, base: base.notes, local: own) { $0.uid == userID },
            stickers: merge(stickers, base: base.stickers, local: local.stickers),
            photoOrder: order,
            pagePlaces: mergingPlaces(local.pagePlaces, since: base), dayOffset: dayOffset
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
