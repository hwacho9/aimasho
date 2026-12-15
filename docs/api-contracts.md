# aimasho API contracts — MVP Phase 0–9

All callable functions run in `asia-northeast1` and require Firebase Authentication. Anonymous accounts can participate in basic meetup flows. Some operations require registered accounts. The SwiftUI app currently stores its data locally.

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
