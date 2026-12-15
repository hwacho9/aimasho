# aimasho Firebase API 연동 가이드

SwiftUI 앱은 일기와 사진을 기기에 저장합니다. 아래는 별도로 실행하고 검증할 수 있는 Firebase 백엔드의 기능입니다. 앱 사용법은 [Apple 앱 가이드](./apple-native.md)를 참고하세요.

## 1. 로컬 검증

Node.js 22와 Firestore 에뮬레이터용 Java를 준비합니다. 저장소 루트에서 다음 명령을 실행합니다.

```sh
npm ci
npm --prefix functions ci
npm run check
npm test
```

`npm run check`는 Functions의 ESLint와 TypeScript 빌드를 실행합니다. `npm test`는 단위 테스트를 실행합니다.

### 인증부터 데이터 저장까지 확인하기

첫 번째 터미널에서 `npm run emulators:e2e`를 실행한 뒤, 준비가 끝나면 두 번째 터미널에서 `npm run test:e2e:api`를 실행합니다. 테스트는 `demo-aimasho-e2e` 프로젝트와 로컬 Auth(9099), Functions(5001), Firestore(8080)를 사용합니다. [테스트 설정](../firebase.e2e.json)은 지도 모의 데이터를 사용하도록 [데모 환경](../functions/.env.demo-aimasho-e2e)과 함께 관리합니다.

### 지도 환경 변수

실제 지도 API를 사용할 때만 [환경 변수 예시](../functions/.env.example)를 참고해 `functions/.env`를 설정합니다.

```dotenv
USE_MOCK_MAPS=true
GOOGLE_MAPS_SERVER_API_KEY=
```

지도 서버 키는 Functions에서만 읽습니다. Swift 앱에 포함하거나 저장소에 커밋하지 않습니다.

## 2. Callable API

기본 리전은 `asia-northeast1`입니다. Firebase Authentication으로 로그인한 익명 사용자도 기본 약속 흐름에 참가할 수 있습니다. 등록 계정이 필요한 기능은 아래에 따로 표시했습니다. 초대 링크용 제목을 반환하는 `getPublicMeetupMetadata`는 별도의 공개 HTTP 함수입니다.

### 약속 및 일정

| 함수 | 호출 주체 | 설명 |
| --- | --- | --- |
| `createMeetup` | 로그인 사용자 | 약속과 후보 시간을 생성합니다. `roomId`를 전달하면 Room 멤버를 참가자로 추가합니다. |
| `getMeetupInvitePreview` | 로그인 사용자 | 초대 링크에서 가입 전에 보여줄 제목·호스트 정보를 가져옵니다. |
| `joinMeetup` | 로그인 사용자 | 표시 이름으로 약속에 참가합니다. |
| `upsertVote` | 참가자 | 후보 시간에 `YES` / `MAYBE` / `NO` 투표를 저장합니다. 응답 마감 이후에는 새 응답을 거절합니다. |
| `calculateScheduleRecommendation` | 참가자 | `NO` 최소 → `YES` 최대 → 점수 순으로 후보 시간을 추천합니다. |
| `confirmSchedule` | 호스트 | 시간을 확정하며 장소 확정 여부와 출발지 수집 설정에 따라 다음 상태를 결정합니다. |

`createMeetup`의 대표 요청입니다.

```json
{
  "displayName": "성화",
  "title": "친구들과 저녁",
  "description": "선택 사항",
  "durationMinutes": 120,
  "candidateSlots": ["2027-08-21T10:00:00.000Z"]
}
```

`roomId`는 기존 Room에 속한 모임을 만들 때만 보냅니다. `responseDeadline`을 지정한다면 미래의 ISO 날짜·시간을 사용합니다. 서버는 마감 후 투표와 후보 추가를 거절합니다.

### 출발지·장소·경로

| 함수 | 호출 주체 | 설명 |
| --- | --- | --- |
| `searchPlaces` | 로그인 사용자 | 텍스트로 장소를 검색합니다. Google Places 또는 모의 데이터가 응답합니다. |
| `saveOrigin` | 참가자 | 자신의 출발지를 저장합니다. 정확한 좌표는 본인과 서버만 볼 수 있습니다. |
| `getOriginCollectionStatus` | 참가자 | 참가자별 출발지 등록 여부만 확인합니다. |
| `beginLocationSelection` | 호스트 | 출발지가 2개 이상일 때 장소 선택 단계로 전환합니다. |
| `getMeetingPointRecommendations` | 참가자 | `FAIR`(공평) 또는 `FAST`(빠름) 기준의 중간지점 후보를 계산합니다. |
| `confirmMeetingPlace` | 호스트 | 추천 후보 또는 검색 장소를 약속 장소로 확정합니다. |
| `calculateRoutes` | 참가자 | 현재 비활성화되어 있어 유효한 참가자 요청에 `failed-precondition`을 반환합니다. |
| `registerDeviceToken` | 참가자 | 약속 참가 여부를 확인하고 본인의 FCM 토큰을 저장합니다. |

`saveOrigin` 요청 형식입니다.

```json
{
  "meetupId": "약속 ID",
  "origin": {
    "placeId": "Google Place ID 또는 mock ID",
    "name": "渋谷駅",
    "address": "東京都渋谷区道玄坂1丁目",
    "latitude": 35.658034,
    "longitude": 139.701636
  }
}
```

정확한 출발지 좌표는 `meetups/{meetupId}/privateOrigins/{uid}`에 저장합니다. `getOriginCollectionStatus`는 다른 참가자의 출발지 등록 여부를 반환하며 해당 참가자의 `originArea`는 `null`로 처리합니다.

### 정산

| 함수 | 호출 주체 | 설명 |
| --- | --- | --- |
| `createExpense` | 참가자 | 엔화 정수 금액, 결제자, 분담 대상을 기록합니다. |
| `updateExpense` | 지출 등록자 | 기존 지출의 항목·금액·결제자·분담 대상을 수정합니다. |
| `deleteExpense` | 지출 등록자 | 본인이 등록한 지출 항목을 삭제합니다. |
| `calculateSettlementResult` | 참가자 | 참가자별 잔액과 송금 목록을 계산합니다. |

금액은 소수점 없는 엔화 정수만 허용합니다. 서버는 지출 등록자에게만 수정과 삭제를 허용합니다. 이 기능은 정산 안내만 제공하며 실제 결제를 실행하지 않습니다.

### 프로필 및 Room

| 함수 | 호출 주체 | 설명 |
| --- | --- | --- |
| `saveProfile` | 로그인 사용자 | 표시 이름과 계정 상태를 저장합니다. |
| `getMeetupRelationships` | 약속 참가자인 등록 계정 | 현재 약속에서 함께한 등록 사용자별 약속 횟수와 관계 단계를 표시할 수 있는 집계를 가져옵니다. |
| `getMyRelationships` | 등록 계정 | 내 프로필에 표시할 전체 관계 목록을 최근 약속 순으로 가져옵니다. |
| `getFriendHistory` | 등록 계정 | 특정 친구와 함께한 횟수, 약속 목록, 둘만의 Journey 장소를 가져옵니다. |
| `getMyTravelTimeline` | 등록 계정 | 완료된 약속 장소를 날짜순으로 가져와 Journey 재생 화면에 사용합니다. |
| `saveDefaultOrigin` | 등록 계정 | 기본 출발지를 저장합니다. |
| `createRoom` | 등록 계정 | Room과 초대 코드를 만듭니다. |
| `getRoomInvitePreview` | 로그인 사용자 | `/r/{inviteCode}`에서 Room 이름·생성자 정보를 보여줍니다. |
| `joinRoom` | 등록 계정 | 초대 코드로 Room에 참가합니다. |
| `getMyRooms` | 등록 계정 | 현재 계정이 참여한 Room 목록을 가져옵니다. |
| `getRoomDetail` | Room 멤버 | 멤버와 Room 약속 목록을 가져옵니다. |

#### 친구 관계·약속 횟수 집계

관계 데이터는 **프로필을 저장한 등록 계정끼리만** 생성합니다. 같은 약속의 참가자로 기록된 두 사람이 있으면 그 약속을 한 번으로 세며, 익명 참가자는 집계와 관계 화면에 포함하지 않습니다. 동일 약속을 새로고침하거나 재참여해도 서버가 약속별 사용자 쌍 마커를 확인하므로 중복 증가하지 않습니다.

익명 계정을 등록 계정으로 전환하면 `saveProfile`과 관계 조회 시점에 과거 참여 약속도 한 번씩 보정합니다. 화면용 관계 단계는 다음 기준입니다.

| 함께한 약속 수 | 관계 단계 |
| --- | --- |
| 1회 | 새로운 친구 |
| 2–3회 | 함께 만나는 사이 |
| 4–7회 | 자주 만나는 친구 |
| 8회 이상 | 찐친 |

두 조회 API의 응답 항목은 아래와 같습니다.

```json
{
  "relationships": [
    {
      "otherUid": "친구 Firebase UID",
      "displayName": "유키",
      "sharedMeetupCount": 4,
      "lastMeetupId": "가장 최근에 함께한 약속 ID"
    }
  ]
}
```

관계 문서는 `users/{uid}/relationships/{otherUid}`에 서버만 기록합니다. 클라이언트는 다른 사람의 전체 관계 목록을 Firestore에서 직접 읽을 수 없고, 자신의 데이터만 위 Callable API를 통해 받습니다.

#### 방문 장소 기록

`getMyTravelTimeline`은 완료된 약속의 `planItems`에서 완료 처리된 장소를 찾고, 없으면 확정된 모임 장소를 사용합니다. 사용자가 저장한 장소만 포함하며 백그라운드 GPS 기록을 수집하지 않습니다. `summary`는 완료한 약속 수, 고유 장소 수, 전체 방문 지점 수를 담고, `getFriendHistory`는 같은 `stops` 형식으로 두 사람의 방문 기록을 반환합니다.

### 친구와 모임별 기록

| 함수 | 입력 | 권한과 동작 |
| --- | --- | --- |
| `getMyMeetups` | 없음 | 익명 사용자를 포함해 자신이 생성하거나 참여한 약속을 조회합니다. |
| `getMySocialOverview` | 없음 | 등록 사용자가 친구와 모임 기록을 조회합니다. |
| `getMeetupMemories` | `meetupId` | 모임 참가자가 최신 글을 최대 100개 조회합니다. |
| `saveMeetupMemory` | `meetupId`, `body` | 불참으로 표시되지 않은 등록 참가자가 완료된 모임에 280자 이내의 글을 저장합니다. |
| `deleteMeetupMemory` | `meetupId` | 모임 참가자가 자신의 글만 삭제합니다. |

서버는 `meetups/{meetupId}/memories/{uid}`에 모임당 한 사람의 글을 하나씩 저장합니다. 다시 저장하면 기존 글을 수정합니다. 이 API에는 사진 업로드 기능이 없습니다.

## 3. 장소 추천과 알림

`USE_MOCK_MAPS`를 생략하거나 `true`로 두면 모의 데이터를 사용합니다. `false`로 바꾸면 장소 검색과 상세 조회에 Google Places API를 사용하고 중간 지점 추천에 Routes API의 이동 시간을 사용합니다. 개인별 출발 시각 계산과 출발 알림은 `DEPARTURE_TIME_FEATURE_ENABLED` 설정으로 꺼져 있습니다.

일정 알림은 별도로 동작합니다. 참가자는 미래 일정이 확정된 모임에서 `setMeetupReminderPreference`에 다음과 같이 요청합니다.

```json
{
  "meetupId": "약속 ID",
  "enabled": true,
  "locale": "ko",
  "token": "FCM 기기 토큰",
  "platform": "ios"
}
```

서버는 24시간 전, 1시간 전, 10분 전 중 아직 지나지 않은 시각에 알림을 예약합니다. `sendMeetupReminders`는 매분 발송할 작업을 찾습니다. 일정이 바뀌면 예약을 갱신하고 완료·취소·삭제 시 남은 예약을 제거합니다. 토큰이 바뀌면 `registerPushToken`으로 갱신합니다.

## 4. 운영과 배포

- `npm run deploy:backend`는 Functions를 빌드하고 `aimasho` 프로젝트에 Functions와 Firestore 규칙·인덱스를 배포합니다. `npm run deploy`는 검사 후 같은 배포를 실행합니다. 로컬 검증에는 배포가 필요 없습니다.
- [Storage 규칙](../firebase/storage.rules)은 모든 읽기와 쓰기를 차단하며 현재 배포 명령에는 포함되지 않습니다.
- [Firestore 규칙](../firebase/firestore.rules)과 [인덱스](../firebase/firestore.indexes.json)를 변경하면 관련 사용자 권한과 쿼리를 에뮬레이터에서 검증합니다.
- 서버 키, 서비스 계정과 APNs 키는 Git에 넣지 않습니다.

주요 요청과 응답 형식은 [API 명세](./api-contracts.md)를 참고하세요.
