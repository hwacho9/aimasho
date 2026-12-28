# aimasho API contracts — MVP Phase 0–9

All callable functions run in `asia-northeast1` and require Firebase Authentication. Anonymous accounts can participate in basic meetup flows. Some operations require registered accounts. This page covers the older meetup service. For DiaryRoll personal and shared diaries, see [Firestore and Cloud Functions](./firebase-operations.md).

## `createMeetup`

```json
{
  "displayName": "성화",
  "title": "大学の友だちと夜ごはん",
  "description": "任意",
  "durationMinutes": 120,
  "candidateSlots": ["2027-08-21T10:00:00.000Z"]
}
```

Returns `{ "meetupId": "..." }`. It creates the host participant and 1–12 candidate slots atomically. An optional `responseDeadline` must be in the future.

## `getMeetupInvitePreview`

A request with `{ "meetupId": "..." }` returns `meetupId`, `title`, nullable `description`, `hostName`, `status`, and `isAlreadyParticipant`.

## `joinMeetup`

A request with `{ "meetupId": "...", "displayName": "유키" }` creates or updates the caller's non-host participant record.

## `upsertVote`

Input `{ "meetupId": "...", "slotId": "...", "status": "YES" | "MAYBE" | "NO" }`. When `responseDeadline` is set, schedule votes and candidate additions are rejected after the deadline.

## `calculateScheduleRecommendation`

A request with `{ "meetupId": "..." }` returns the schedule ranking. Ordering is `NO` ascending → `YES` descending → weighted score descending → datetime ascending. `YES = 2`, `MAYBE = 1`, `NO = 0`.

## `confirmSchedule`

The host submits `{ "meetupId": "...", "slotId": "..." }`. The response includes `slotId`, `confirmedDateTime`, and `status`. The status is `READY` when a place is set, `LOCATION_SELECTING` if no place is set and origin collection is disabled, or `SCHEDULE_CONFIRMED` otherwise.

## Phase 4–6: origin, place, routes

`searchPlaces` accepts `{ "query": "渋谷" }` and returns server-provided places. `saveOrigin` accepts `{ "meetupId", "origin" }`. Exact coordinates are written only to `privateOrigins/{uid}`. Other participants can see only `hasOrigin`.

`beginLocationSelection` is host-only and requires at least two origins. `getMeetingPointRecommendations` accepts `{ "meetupId", "mode": "FAIR" | "FAST" }`. FAIR ranks `average + standardDeviation × 1.5 + maximum × 0.25`, while FAST ranks only average duration. `confirmMeetingPlace` is host-only.

`calculateRoutes` currently returns `failed-precondition` for authorized participants. Departure alerts are disabled. `registerDeviceToken` accepts `{ "meetupId", "token" }` and saves the participant’s FCM token without scheduling a departure alert.

`setMeetupReminderPreference` accepts `{ "meetupId", "enabled", "locale", "token", "platform" }`. `token` is required only when enabling. It opts the caller into reminders 24 hours, 1 hour, and 10 minutes before the confirmed schedule. `registerPushToken` refreshes the signed-in user's stored token when FCM rotates it. `sendMeetupReminders` runs every minute and sends due reminders independently from route/departure calculation. A schedule change replaces pending reminder jobs. Completion, cancellation, and deletion remove them.

## Phase 7: settlement

`createExpense` accepts `{ "meetupId", "title", "amount", "paidByUid", "participantUids" }`. Amount is integer JPY. `calculateSettlementResult` returns balances and a transfer list. It does not initiate payments.

## Phase 8: profiles and Rooms

`saveProfile` and `saveDefaultOrigin` support registered accounts. `createRoom`, `joinRoom`, `getMyRooms`, `getRoomDetail`, and `getRoomInvitePreview` manage persistent Room membership. Room creation and joining reject anonymous accounts. Room invite URLs use `/r/{inviteCode}`.

`getMeetupRelationships` accepts `{ "meetupId": "..." }` from a meetup participant and returns the caller's relationship summaries for other registered participants in that meetup. `getMyRelationships` has no input and returns the caller's summaries ordered by the most recent shared meetup. Each item is `{ "otherUid", "displayName", "sharedMeetupCount", "lastMeetupId" }`.

`getFriendHistory` accepts `{ "otherUid": "..." }` and returns the shared meetup list, completed count, and chronological `stops` used by the two-person Journey player.

`getMyTravelTimeline` has no input and is loaded separately from the home dashboard. It returns only places deliberately saved on completed meetups, in chronological order. It does not read or store continuous GPS history.

```json
{
  "stops": [{
    "id": "meetup-id:0",
    "meetupId": "meetup-id",
    "title": "저녁 약속",
    "visitedAt": "2026-08-21T10:00:00.000Z",
    "sequence": 0,
    "place": {
      "placeId": "places/example",
      "name": "渋谷駅",
      "latitude": 35.658034,
      "longitude": 139.701636
    }
  }],
  "summary": {
    "completedMeetupCount": 1,
    "uniquePlaceCount": 1,
    "totalStops": 1
  }
}
```

Only pairs with saved registered profiles are counted. A pair has at most one count per meetup, including retries and re-joins. When an anonymous account later becomes registered through `saveProfile`, relationship history is backfilled from its prior meetup participations.

## Shared notes

`getMyMeetups` lists the signed-in user's meetups. `getMySocialOverview` returns `friends`, `memories`, and `limited` for registered users.

Participants call `getMeetupMemories` with `{ "meetupId" }` to read up to 100 notes, newest updates first. Registered participants who have not declined a completed meetup may call `saveMeetupMemory` with `{ "meetupId", "body" }` to create or replace their own text note (up to 280 characters). `deleteMeetupMemory` takes `{ "meetupId" }` and deletes only the caller's note. These functions do not store photos.

## DiaryRoll photo dates

Build 15 sends `X-Diary-Multi-Day: 1` on every `sharedDiary` request, including device registration. Photos, scenes, activity items and push routes can include `dayOffset`, a signed calendar-day difference from the diary start date. An absent day means zero. The clock fields remain `minute` (0–1439) and `hour` (0–23). Scene identity is the pair of day and hour.

Use `dayOffset` on `add` and on the scene in `edit`. For `retime`, send the minute and omit the day to preserve it, or explicitly send zero to return to the start date. Photos are ordered by day and then minute. Placement, notes, stickers and page names belong to a particular day and hour.

Without the header, clients receive the start date's content. If a filtered response would hide the caller's uploads, the server returns 409 to preserve local originals. Older clients cannot change a multi-day album's date, delete it or issue new invitations to content they cannot see. Update all devices before editing dates. Devices registered with `multiDay: true` can receive pushes for additional days.

## DiaryRoll place names

The [`sharedDiary` endpoint](../functions/src/diary/service.ts) extends the diary's existing `place` field with independent photo and page names. These fields are supported in production for build 14. Each name fits on one line, with at most 80 graphemes after trimming and 512 UTF-8 bytes before trimming. The API accepts names only.

| Action | Caller | Place fields |
| --- | --- | --- |
| `updateAlbum` | Diary owner | `place` sets the location for the whole diary. Omit it to keep the current name or send `""` to clear it. |
| `add` | Member | Optional `place` sets `photos[].place` on creation. Retrying an existing photo ID preserves the saved name. |
| `retime` | Photo author | Include `minute` even for a place-only change. Omit `place` to keep it or send `""` to clear it. |
| `edit` | Member | Send the current `revision` and a full scene. Omit `scene.pagePlaces` to preserve it, send a map such as `{"0":"Station","1":"Beach"}` to replace it for that hour, or send `{}` to clear it. |

Page keys are decimal strings from `"0"` to `"49"`, four photos per page. Moving or removing a photo leaves page names intact on the server. The client sends a separate scene edit to shift or remove page names. Snapshots omit empty names and maps.

## DiaryRoll 앱 내 알림 조회

운영 [`sharedDiary` 함수](../functions/src/diary/service.ts)는 `asia-northeast1`의 HTTPS `POST` 요청을 처리한다. 헤더는 `Authorization: Bearer <Firebase ID token>`과 `Content-Type: application/json`을 사용한다. 본문에는 `{"action":"activity"}`만 보낸다. 계정은 인증 토큰으로 결정한다.

응답의 `items` 배열에는 본인이 볼 수 있는 최근 30일의 알림이 최신순으로 최대 50건 들어간다. 각 항목에는 `id`(알림 UUID), `diaryID`(일기 UUID), `kind`, `createdAt`(Unix 초), `title`(일기 제목), `person`(상대방의 표시 이름)이 있다.

| `kind` | 표시 대상과 추가 필드 |
| --- | --- |
| `inviteReceived`, `inviteSent` | 유효한 직접 초대를 받은 사람과 보낸 사람이 각자 확인한다. `expiresAt`은 해당 초대의 만료 시각(Unix 초)이다. |
| `accepted`, `declined`, `joined` | 일기를 만든 사람이 수락, 거절, 링크 참여를 확인한다. 수락과 참여에는 새 참여자의 `personUID`가 포함된다. 직접 초대가 유효한 동안 링크로 참여해도 `accepted`로 처리한다. |
| `photo` | 업로드한 사람을 제외한 참여자에게 `personUID`, 묶음에 남은 사진 중 마지막으로 업로드한 사진의 `photoID`, 조회 시점의 촬영 시간대 `hour`(0~23)를 반환한다. 남은 사진이 두 장 이상일 때만 `photoCount`를 포함한다. 모두 삭제되면 항목을 제외한다. |
| `note`, `sticker`, `both` | 작성자를 제외한 참여자에게 `personUID`, `hour`(0~23), `page`(0~49)를 반환한다. 한 번의 편집에서 두 종류를 추가하면 `both` 한 건으로 묶는다. 새 한마디의 페이지가 없으면 0을 사용한다. |

응답은 `Cache-Control: private, no-store`를 사용한다. 추가 요청 필드는 HTTP 400 `invalid`, 인증 실패는 401 `unauthenticated`, UID별 분당 30회 초과는 429 `limit`으로 응답한다. 오류 본문은 `{"error":"limit"}` 형식이다.

앱은 `{"action":"inbox"}`의 `invitations`로 받은 초대의 유효성을 확인한다. `activity`를 지원하지 않는 서버나 기록에 없는 이전 초대도 처리할 수 있다. 응답할 때는 일기 ID를 `id`로 보내며 `accept`에는 본인의 `name`도 포함한다. `decline`에는 이름을 보내지 않는다. [알림 기록과 접근 권한](./database.md#앱-내-알림-기록)
