# DiaryRoll 데이터베이스와 Firebase 함수

[운영 함수 56개 CSV](./firebase-functions.csv) · [상세 ERD](./database.md) · [공동 일기 설정](./shared-diaries.md)

```mermaid
flowchart LR
    App["DiaryRoll 앱"] --> Local["개인 일기 · 기기 저장"]
    App --> Auth["Firebase Authentication"]
    App -->|공동 일기| API["sharedDiary"]
    API -->|ID 토큰 검증| Auth
    App -->|본인 복구 목록| Directory["users/{uid}.diaryBookIDs"]
    API --> Book["sharedDiaries"]
    API -->|친구 직접 초대| Requests["sharedDiaryRequests"]
    API -->|링크와 QR| Links["sharedDiaryInvites"]
    API --> Media["images · JPEG"]
    API -->|푸시 대기열에 등록| Event["sharedDiaryActivity"]
    Event --> Push["sendDiaryActivity"]
    Book -->|현재 멤버| Push
    Devices["sharedDiaryDevices"] --> Push
    Push --> APNs["APNs · 참여자 기기"]
```

## 01. 운영 현황

2026년 12월 20일 23시 기준 · 한국·일본 시간(UTC+9) · Firebase 프로젝트 `aimasho` · iOS 1.0.0 (10)

개인 일기는 기기에 보관한다. 조사 당시 공동 일기에서는 `sharedDiary`가 사용자 요청 20종을 처리하고, `sendDiaryActivity`가 새 한마디와 스티커 알림을 보냈다. 같은 프로젝트에 이전 약속 서비스 함수 54개가 함께 배포되어 있었다.

### 운영에서 확인한 범위

| 구분 | 확인 결과 |
| --- | --- |
| Firebase Functions | 총 56개가 ACTIVE 상태다. 모두 2세대, Node.js 22, `asia-northeast1`에 배포돼 있다. |
| 호출 방식 | 인증이 필요한 Callable 51개, HTTP 2개, 예약 실행 2개, Firestore 문서 생성 트리거 1개다. |
| Cloud Firestore | `(default)` 데이터베이스는 Native 모드, 위치는 `nam5`다. 함수 실행 리전과 다르다. |
| 코드와 운영의 차이 | 조사 당시 소스에서 내보낸 함수 57개 중 `getPlaceDetails`만 배포 목록에 없었다. 이후 이 함수를 소스에서도 제거했다. |

### 최근 7일간 관측한 요청

2026년 12월 13일 23시부터 20일 23시까지 Cloud Monitoring의 Cloud Run 요청 수를 서비스별로 합산했다. 배포 상태는 요청 빈도와 별개다.

| 함수 | 요청 수 | 응답과 해석 |
| --- | --- | --- |
| `sharedDiary` | 840 | 2xx 832건, 4xx 8건. 요청 단위 통계로 사용자 수와 실패 원인은 알 수 없다. |
| `sendDiaryActivity` | 0 | 문서 생성 트리거가 연결돼 있다. 이 기간의 지표로 실기기 수신은 확인할 수 없다. |
| `sendDepartureNotifications` | 10,080 | 모두 2xx. 현재 소스에서 출발 알림 기능은 꺼져 있어 호출 즉시 종료한다. |
| `sendMeetupReminders` | 10,085 | 모두 2xx. 매분 실행해 기한이 된 약속 알림을 찾는다. |
| 나머지 52개 | 미관측 | 이 조회 구간에 해당 서비스의 요청 시계열이 없었다. |

> ACTIVE는 배포 상태다. 예약 함수의 요청 수와 실제 알림 발송 수는 따로 확인해야 한다. 이 보고서는 운영 사용자 문서나 사진을 열지 않고 작성했다.

## 02. 기기와 서버의 역할

사진을 어디에 추가했는지에 따라 저장 위치가 달라진다. 친구를 태그한 개인 일기도 기기에만 남는다. 공동 일기를 만들거나 초대를 수락해야 다른 계정과 사진을 주고받는다.

### 데이터 흐름

1. 앱이 Firebase Authentication에서 익명 또는 Apple 연동 계정의 ID 토큰을 받는다.
2. `sharedDiary`가 토큰과 요청을 검증하고 일기 멤버와 작성자 권한을 확인한다.
3. 함수가 Admin SDK로 Firestore에서 일기 정보를 읽거나 사진과 장면을 저장한다.
4. `sendDiaryActivity`가 [새 사진, 한마디와 스티커](#빌드-14-운영-업데이트)를 APNs로 알린다.

### 앱 안에 남는 데이터

| 저장 위치 | 저장하는 정보 |
| --- | --- |
| `Aimasho/diaries.json` | Application Support 아래에 일기 목록과 최근 선택 ID를 둔다. 공동 일기는 마지막 서버 상태인 `sharing.base`도 저장한다. 만든 사람은 `sharing.pendingInvites`에 초대 중인 친구의 기기 내 번호와 표시 기한을 따로 둔다. |
| `Aimasho/Photos/{UUID}.jpg` | 개인 사진과 내려받은 사진을 파일로 보관한다. 앱으로 가져온 사진은 원본 메타데이터를 제거하고 긴 변을 최대 1,800픽셀로 줄인다. |
| 일기와 UserDefaults | 별표·종이 스타일은 일기 사본에, 언어·친구별 사진첩 고정·표시 이름 캐시는 기기 설정에 둔다. |
| Keychain | 계정 갱신 토큰과 Apple 연동 식별자를 기기에 보관한다. |

### 새 기기에서 복구할 때

Apple 계정을 연결한 사용자는 자신의 `users/{uid}.diaryBookIDs`를 Firestore REST로 읽고 중복 없이 추가한다. 앱은 최대 1,024개의 ID를 처리하며 복구 시 10권씩 조회한다. 각 ID마다 함수가 현재 멤버인지 다시 확인한다.

> 복구 목록에 ID가 있어도 앨범 열람 권한은 생기지 않는다. 개인 일기와 Apple 계정에 연결하지 않은 익명 사용자의 기록은 이 경로로 새 기기에 복구할 수 없다.

## 03. 공동 일기의 Firestore 구조

일기 한 권의 중심은 `sharedDiaries/{id}`다. 멤버·사진 정보·시간대별 장면을 한 문서에서 관리하고, 각 JPEG는 별도 하위 문서에 분리한다. 사진을 열 때 필요한 파일만 요청한다.

> **2026년 12월 26일 업데이트** · 빌드 11에 맞춰 `sharedDiary`와 `sendDiaryActivity`를 배포했다. 각각 `shareddiary-00004-wal`, `senddiaryactivity-00002-yoy`가 활성 상태로 전체 트래픽을 받는 것을 확인했다. 장소는 [선택 필드](./database.md)라 기존 문서를 일괄 수정하지 않았다. 영어 알림 등록과 발송을 지원하고, 초대 페이지는 `aimasho-invite` 사이트에만 배포했다. 위의 함수별 요청 수는 기존 조사 기간의 값이다.

### 문서 경로와 주요 필드

| Firestore 경로 | 데이터와 역할 |
| --- | --- |
| `sharedDiaries/{id}` | `id, owner, title, date, dayZone, revision`과 `members[], photos[], scenes[]`. 장소를 지정하면 `place`에 이름을 저장한다. 삭제 후에는 `deleted, ownerHash, memberHashes[]`만 유지한다. |
| `sharedDiaries/{id}/images/{photoID}` | `jpeg`는 Firestore Bytes다. 개별 삭제 시 `deletedBy`만 남겨 늦은 재전송을 차단한다. |
| `sharedDiaryInvites/{tokenHash}` | `id, issuer, expiresAt, reusable`. 이전 1인용 링크는 사용 시 `acceptedBy`를 기록한다. |
| `sharedDiaryRequests/{id}` | 일기당 한 문서에 직접 초대받은 계정의 UID 배열 `recipients[]`와 가장 늦은 만료 시각 `expiresAt`을 둔다. 먼저 만료되는 초대는 `earlierExpirations[]`에 `uid`와 `expiresAt`을 함께 기록한다. |
| `sharedDiaryAvatars/{uidHash}` | `avatar.preset` 12종 중 하나 또는 `avatar.jpeg` Base64 문자열. 정사각형 160px, 원본 JPEG 최대 24,000바이트다. |
| `sharedDiaryQuotas/{uidHash}` | `minute`은 Unix 시간을 분으로 내린 값이다. 요청 이름별 카운터를 함께 기록한다. |
| `sharedDiaryDevices/{installationHash}` | `owner, token, locale, environment, updatedAt`. 설치마다 한 계정에 연결하며 소유자는 UID 해시다. |
| `sharedDiaryActivity/{id}-{revision}` | `diaryID, hour, page, kind, recipients[], created`. 전송 중 `lease`와 재시도할 `pending[]`이 추가될 수 있다. |
| `users/{uid}` | `diaryBookIDs[]`에 복구할 공동 일기 UUID를 보관한다. 기존 약속 서비스와 같은 사용자 문서를 쓴다. |

### 문서 안의 배열

| 필드 | 값과 제약 |
| --- | --- |
| `members[]` | `uid, name`. 만든 사람 포함 최대 8명이다. 참여 당시 이름과 계정의 최신 프로필 사진을 조합해 보여 준다. |
| `photos[]` | `id, uid, minute`. 하루의 0~1,439분, 최대 200장이다. JPEG 한 장 최대 700,000바이트, 한 변 최대 4,096픽셀이다. |
| `scenes[]` | `hour, title, notes[], stickers[], photoOrder?`. 0~23시마다 한마디와 스티커를 각각 최대 32개 저장한다. |

이름이 Hash로 끝나는 문서 키는 해당 값의 SHA-256 해시다. 서버 날짜는 Unix 초, 만료 시각은 Firestore Timestamp다. 기기에서 Swift Date를 기본 인코딩할 때는 2001년 기준이므로 날짜 변환이 필요하다.

### 빌드 14 운영 업데이트

2026년 12월 27일 한국·일본 시간 11시 02분에 `sendDiaryActivity`를 배포하고 11시 04분에 `sharedDiary`를 배포했다. `asia-northeast1`에서 각각 `senddiaryactivity-00003-xen`, `shareddiary-00006-yav`가 ACTIVE 상태임을 확인했다. 푸시 함수의 기존 APNs 키 연결과 Firestore 트리거를 유지했다. 인증 없이 보낸 알림함 요청은 HTTP 401로 거절됐다.

[페이지와 사진의 장소](./shared-diaries.md#장소를-함께-기록하기)를 운영에 반영했다. `sharedDiary`의 `add`와 `retime`은 사진 작성자가 정한 `photos[].place`를, `edit`는 참여자가 정한 `scenes[].pagePlaces`를 처리한다. 일기 한 권의 `place`와 독립적이다. 이름만 저장하며 장소를 바꿔도 푸시는 보내지 않는다. 선택 필드이므로 기존 문서를 일괄 변환할 필요가 없다.

[알림함](./shared-diaries.md#앱-내-알림함)은 `sharedDiary`의 새 요청 `activity`로 본인의 초대와 활동 기록을 조회한다. 분당 30회까지 요청할 수 있다. [데이터 구조](./database.md)에 설명한 `sharedDiaryHistory`에는 계정당 최근 30일 이내 기록을 최대 50건 유지한다. 만료된 항목은 읽고 쓸 때 걸러낸다. 사용하지 않는 계정의 만료 문서를 자동으로 삭제하려면 `expiresAt`에 별도 TTL 설정이 필요하다. 푸시 발송 함수는 이 기록을 사용하지 않는다.

[사진 푸시](./shared-diaries.md#iphone-알림)는 `kind: "photo"`로 처리한다. 설정 문구와 사진 ID를 이용한 페이지 이동은 빌드 14에 포함된다.

## 04. 빌드 14의 sharedDiary 요청 22종

2026년 12월 27일 기존 HTTPS 함수 `sharedDiary`에 `inviteFriends` 요청을 추가해 배포했다. 앱에서 기존 공동 일기에 친구를 더 초대하는 기능은 빌드 13부터 제공한다. 아래 명세는 저장소의 [함수 코드](../functions/src/diary/service.ts)를 기준으로 한다.

앱은 `https://asia-northeast1-aimasho.cloudfunctions.net/sharedDiary`에 JSON을 POST한다. 요청의 `action`이 작업을 결정한다. 모든 요청에 Firebase ID 토큰이 필요하며 서버는 토큰 취소 여부도 검사한다.

| action | 권한 | 처리 내용 | 분당 |
| --- | --- | --- | --- |
| `create` | 인증 사용자 | 새 앨범을 만들고 선택한 친구에게 직접 초대를 보낸다. | 12 |
| `read` | 멤버 | 일기 전체를 읽는다. revision 지정 시 변경을 최대 15초 기다린다. | 120 |
| `updateAlbum` | 만든 사람 | revision을 확인하고 앨범명·날짜·시간대·장소를 바꾼다. 장소를 생략하면 유지하고 빈 문자열을 보내면 지운다. | 30 |
| `deleteAlbum` | 만든 사람 | 앨범을 닫고 복구 목록·대기 초대·사진·링크를 정리한다. | 12 |
| `invite` | 만든 사람 | 초대 토큰과 24시간 뒤의 만료 시각을 반환한다. | 20 |
| `inviteFriends` | 만든 사람 | 기존 일기에 추가 초대를 보내고 현재 대기 중인 모든 UID를 `recipients[]`로 반환한다. | 20 |
| `preview` | 링크 소지자 | 제목·인원·참여 여부·만료 등 최소 정보만 확인한다. | 60 |
| `join` | 링크 소지자 | 정원을 검사한 뒤 본인 UID와 이름으로 참여한다. | 30 |
| `inbox` | 본인 | 직접 초대 최대 30건을 조회하고 만료분을 정리한다. | 30 |
| `pending` | 만든 사람 | 해당 앨범에 초대받고 아직 응답하지 않은 UID를 돌려준다. | 60 |
| `accept` | 초대받은 사람 | 대기 목록에서 본인을 빼고 멤버로 등록한다. | 30 |
| `decline` | 초대받은 사람 | 본인의 대기 초대를 거절하고 자리를 반환한다. | 30 |
| `add` | 멤버 | JPEG와 사진 정보, 선택한 장소 이름을 함께 저장하고 새 묶음의 첫 사진을 알린다. 작성자는 인증 UID다. | 60 |
| `image` | 멤버 | 지정한 사진 한 장을 Base64로 반환한다. | 240 |
| `retime` | 사진 작성자 | 촬영 시각이나 사진의 장소 이름을 바꾼다. 시간대가 바뀌면 이전 배치를 정리한다. | 120 |
| `remove` | 사진 작성자 | 사진 목록과 배치에서 지우고 삭제자 기록을 남긴다. | 240 |
| `edit` | 멤버 | 장면 제목·배치·페이지 장소·스티커와 본인의 한마디를 편집한다. | 120 |
| `avatar` | 본인 | 내 프로필 아이콘을 조회한다. 미설정이면 null이다. | 60 |
| `setAvatar` | 본인 | 프리셋 또는 JPEG를 저장한다. null이면 삭제한다. | 20 |
| `avatars` | 멤버 | 함께 참여 중인 멤버들의 아이콘을 조회한다. | 120 |
| `activity` | 본인 | 초대, 사진, 한마디와 스티커 알림을 최근 30일 이내 최대 50건까지 조회한다. | 30 |
| `notifications` | 본인 | 해당 설치의 APNs 기기를 등록하거나 해제한다. | 30 |

> 한도는 1분 단위로 UID와 action별로 따로 센다. 입력 검증 다음에 횟수를 기록하므로 이후 권한 검사에서 거절된 요청도 포함된다. 요청 본문은 최대 2,000,000바이트, 일기 정보는 JSON 기준 800,000바이트다.

## 05. 초대부터 앨범 삭제까지

### 친구와 함께 시작하기

앱은 내가 볼 수 있는 공동 일기에서 본인을 제외한 UID를 모아 친구 목록을 만든다. 프로필 이름은 Firebase Auth의 `displayName`에 저장한다. 이름을 바꾸면 이후에 참여할 때 새 이름을 사용한다. 프로필 아이콘은 계정 단위로 관리해 이전 일기에도 반영한다.

| 상황 | 서버에서 일어나는 일 |
| --- | --- |
| 링크나 QR로 초대 | `invite`에서 `reusable: true`로 발급한다. `aimasho-invite.web.app/join`의 # 뒤에 있는 토큰은 웹 요청에 실리지 않는다. 앱에서 `preview`를 거쳐 `join`으로 참여한다. |
| 친구별 사진첩에서 만들기 | 한 명의 사진첩에서는 해당 친구만, 모임에서는 그 모임의 친구들을 `create.friends`에 넣는다. 친구 목록에서 직접 고른 뒤 일기를 만들어도 같은 요청을 쓴다. |
| 이미 만든 공동 일기에 친구 추가 | `inviteFriends`에 일기 ID와 `friends[]`를 보낸다. 새로 초대할 친구의 `uid`와 요청자가 `sourceID`의 일기에 함께 참여 중인지 확인한다. 기존 멤버와 대기 중인 친구는 건너뛴다. 초대만으로 일기 버전이나 멤버 목록이 바뀌지 않는다. |
| 받은 사람의 홈에서 응답 | 앱이 홈에서 `inbox`를 조회한다. 초대받은 계정이 `accept`로 수락하거나 링크로 참여해야 사진과 한마디를 볼 수 있다. `decline`은 해당 계정의 예약만 해제한다. 직접 초대에는 푸시를 발송하지 않는다. |
| 여러 명이 동시에 참여 | 직접 초대한 사람의 자리를 예약한다. 주인 1명과 대기 3명이 있으면 일반 링크로 4명이 더 들어올 수 있다. 링크와 직접 초대 모두 24시간 유효하다. |

오전 10시에 한 명을 초대하고 오후 3시에 다른 친구를 추가하면 두 초대는 각각 다음 날 오전 10시와 오후 3시에 만료된다. 문서의 `expiresAt`은 오후 3시이며, 첫 친구의 오전 10시 기한은 `earlierExpirations`에 남는다. 이 필드가 없는 기존 문서에는 공통 기한을 적용한다. [초대별 만료와 정원 처리](./database.md#친구-목록에서-직접-초대하기)를 참고한다.

### 편집과 충돌 처리

`revision`은 앨범 생성 시 1부터 시작한다. 앱은 로컬 사본을 먼저 저장하고 `sharing.base`와 비교해 차이를 전송한다. 열린 공동 일기에서는 장기 대기 요청을 반복한다. 장면 변경이 충돌하면 최신 상태를 읽고 항목 ID별로 병합한다. 앨범 설정과 전체 삭제는 충돌 시 자동 재시도하지 않는다.

한 시간에 사진 5장이 있으면 첫 페이지에 4장, 다음 페이지에 1장이 나타난다. `photoOrder`에 지정한 사진을 먼저 놓고 나머지를 촬영 시각순으로 붙인다. 한마디는 `id, uid, body, x?, y?, page?`, 스티커는 `id, kind, x, y`로 구성한다. 한마디는 최대 56자, 좌표는 0~1, 페이지는 0~49다.

### 삭제하면 무엇이 남는가

| 범위 | 삭제 조건과 결과 |
| --- | --- |
| 사진 | 작성자만 삭제할 수 있다. 사진 문서가 `deletedBy`만 담은 기록으로 바뀐다. 사진 앱의 원본은 유지된다. |
| 페이지 | 앱이 `remove`와 `edit`를 조합한다. 해당 페이지에 타인의 사진이 있거나 같은 시간대의 해당 페이지와 뒤쪽 페이지에 타인의 한마디가 있으면 삭제를 막는다. |
| 앨범 전체 | 만든 사람만 최신 revision으로 삭제한다. 삭제 표시와 멤버 해시를 남기고 대기 초대 및 복구 목록을 정리한다. 이미지는 10개, 링크는 100개 단위로 지운다. 중단 시 만든 사람이 정리를 재개할 수 있다. |

## 06. 사진·한마디·스티커 알림

공동 일기의 알림은 `sendDiaryActivity`가 Apple Push Notification service(APNs)로 직접 보낸다. 기존 약속 서비스의 FCM 알림과 수신 기기 목록을 공유하지 않는다.

### 공동 일기에서 푸시를 보내는 과정

1. 앱이 알림 권한을 얻고 `notifications`로 설치 ID, 기기 토큰, 언어, 환경을 등록한다. 같은 UID에 최대 8대를 유지한다.
2. 멤버가 `edit`로 새 한마디나 스티커를 추가한다. `add`로 사진을 올려도 알림 대상이 된다. 서버가 일기 갱신과 알림 문서 생성을 한 트랜잭션에서 처리한다.
3. `sharedDiaryActivity/{activityID}`에 문서가 생기면 함수가 수신자 중 현재 참여자만 추린다. 작성자와 이벤트 이후 갱신된 기기는 제외한다. 사진 알림은 해당 사진이 일기에 남아 있는지 확인한다.
4. 설치별로 등록한 앱 언어에 맞춰 한국어, 일본어, 영어로 보낸다. 알림에는 `diaryID, hour, page`가 들어간다. 사진 알림에는 `photoID`를 추가한다. 사진 파일·장소·일기 제목·작성자 이름·한마디 본문은 보내지 않는다.

운영에서 `sharedDiary`의 제한 시간은 45초, 최대 인스턴스는 10개다. `sendDiaryActivity`의 제한 시간은 60초, 최대 인스턴스는 5개다. 두 함수 모두 2026년 12월 27일에 업데이트됐다.

### 전송과 재시도

| 조건 | 처리 |
| --- | --- |
| 한마디·스티커 | 종류는 `note`, `sticker`, `both`다. 한 번에 둘 다 추가하면 한 건으로 묶는다. 기존 항목 이동·수정·삭제만으로는 알림을 만들지 않는다. |
| 사진 | `photo`는 수신자별 [사진 묶음](./database.md#앱-내-알림-기록)의 첫 장에만 보낸다. 같은 사람이 같은 일기에 첫 장부터 90초 이내에 연속으로 추가한 사진은 알림함의 장수만 갱신한다. |
| 중복 이벤트 | 문서 ID에 일기 ID와 새 revision을 쓴다. 65초 동안 처리 권한을 확보하고, 일시 실패 시 `pending`에 기록한 기기만 다시 시도한다. |
| 등록 만료 | 전송 시 등록 갱신 후 90일이 지났거나 APNs가 410 또는 BadDeviceToken을 반환하면 갱신 여부를 재확인하고 해당 등록을 제거한다. |
| 작업 종료 | 처리할 기기가 없거나 전송이 끝나면 작업 문서를 삭제한다. 처리 시점에 생성 후 15분을 넘긴 작업도 폐기한다. |
| 환경과 설정 | TestFlight는 production 환경이다. 서버는 `DIARY_APNS`에서 환경별 설정을 읽는다. 해당 환경의 설정이 없으면 전송을 건너뛴다. |

> 운영에서 트리거 연결을 확인했고 로컬 모의 전송을 검증했다. 실제 기기의 잠금 화면과 알림을 눌렀을 때의 이동은 실기기 검증이 남아 있다.

## 07. 접근 권한과 저장 정책

운영 Firestore 규칙은 저장소의 `firebase/firestore.rules`와 일치한다. 아래 직접 접근 권한과 함수 내부의 권한 검사는 구분한다. `sharedDiary`는 Admin SDK로 접근하기 전에 직접 토큰과 멤버십을 확인한다.

### 클라이언트의 Firestore 직접 접근

| 경로 | 읽기 | 쓰기 |
| --- | --- | --- |
| `sharedDiaries` 및 하위 `images` | 차단 | 차단 |
| `sharedDiary`로 시작하는 초대·기기·활동·프로필·한도 컬렉션 | 차단 | 차단 |
| `users/{uid}` | 본인 | 본인 생성·수정. 문서 삭제 차단 |
| `rooms/{id}` 및 `members` | 해당 방의 멤버 | 차단 |
| `meetups/{id}` 및 일반 하위 문서 | 해당 약속의 참가자 | 차단 |
| `meetups/{id}/privateOrigins/{uid}` | 해당 UID 본인 | 차단 |

### 운영 설정에서 확인한 세 가지

1. 최상위 컬렉션 목록에 `users`, `meetups`, `rooms`, `sharedDiaries`, `sharedDiaryAvatars`, `sharedDiaryDevices`, `sharedDiaryInvites`, `sharedDiaryQuotas`가 나타났다. 대기 초대와 알림 작업은 생성과 삭제 사이에만 존재할 수 있다.
2. `departureNotifications(status, departureTime)`과 `meetupReminders(status, sendAt)` 복합 색인이 READY다. `members.uid`와 `participants.uid`의 컬렉션 그룹 오름차순 색인도 READY다.
3. 설정된 TTL 정책은 조회되지 않았다. 서버는 초대가 만료되면 사용을 막는다. 만료된 직접 초대는 수신함 조회 중 정리될 수 있고 링크 문서는 앨범 삭제 때 정리한다. 만료 시점에 자동으로 모두 사라진다고 가정하면 안 된다.

### 운영 시 주의할 점

기존 약속 서비스는 `privateOrigins`에 출발지 원문을, 참가자 문서의 `originArea`에 출발지 이름을 쓴다. 현황 API는 타인의 출발지 이름을 가리지만 참가자 문서는 같은 약속 참가자가 직접 읽을 수 있다.

> 개인 일기와 기존 약속 서비스의 모임 기록은 독립적으로 보관된다. 기존 약속 서비스의 정리 여부는 해당 클라이언트와 예약 작업의 사용 현황을 별도로 확인한 뒤 결정해야 한다.

## 08. 기존 함수 목록 / 약속과 투표

기존 약속 서비스 함수 54개를 세 표로 정리했다. 이 표의 `getPublicMeetupMetadata`는 공개 HTTP 함수이며 나머지는 Firebase 인증이 필요한 Callable 함수다. 경로의 M은 `meetups/{meetupId}`를 뜻한다.

| 배포 함수 | 코드에서 처리하는 일 |
| --- | --- |
| `createMeetup` | 약속과 호스트를 등록하고 시간 후보·활동 선택지를 만든다. 연결된 방이 있으면 구성원을 반영한다. |
| `joinMeetup` | M/participants에 참가자를 추가하고 등록 회원끼리 관계를 집계한다. |
| `getMeetupInvitePreview` | 참가 전 약속 제목·설명·상태·호스트 이름과 본인의 참여 여부를 확인한다. |
| `getPublicMeetupMetadata` | 공유 카드용 약속 제목만 반환한다. 인증 없이 접근하며 캐시 시간은 300초다. |
| `addCandidateSlot` | 호스트 또는 허용된 참가자가 M/candidateSlots에 시간 후보를 추가한다. 최대 24개다. |
| `upsertVote` | M/votes에 내 UID와 시간 후보 ID를 조합해 응답과 선택적 의견을 기록한다. |
| `calculateScheduleRecommendation` | 후보별 응답과 참가 인원을 기준으로 날짜 후보의 순위를 계산한다. |
| `confirmSchedule` | 호스트가 일정을 확정하고 수신 설정에 따라 알림을 재예약한다. |
| `updateConfirmedSchedule` | 확정 일정을 바꾸고 기존 경로·출발 알림과 재응답 상태를 정리한다. |
| `updateConfirmedScheduleAvailability` | 변경된 확정 일정에 대한 본인의 참석 가능 여부를 갱신한다. |
| `addContentOption` | M/contentOptions에 활동 후보를 추가한다. |
| `toggleContentVote` | M/contentVotes에서 활동 투표를 추가하거나 취소한다. |
| `completeMeetup` | 약속 상태를 완료로 바꾸고 예약된 약속 알림을 제거한다. |
| `cancelMeetup` | 종료되지 않은 약속을 취소하고 약속 알림을 제거한다. |
| `deleteMeetup` | 호스트가 M과 하위 문서, 관련 알림 작업 및 수신 설정을 삭제한다. |
| `getMyMeetups` | 참여·소유 약속을 각각 최대 150건 조회해 합친다. 잘린 경우 limited를 표시한다. |
| `getMyDashboard` | 등록 회원의 약속·방·관계 정보를 모아 대시보드에 표시할 내용을 만든다. |
| `getMySocialOverview` | 등록 회원의 약속과 참가자 정보에서 취소·불참을 제외해 관계 요약을 만든다. |

> 같은 사용자 두 명이 같은 약속에 다시 반영되어도 `M/relationshipPairs`의 기록으로 중복 집계를 막는다. 약속을 삭제할 때 기존 관계 횟수를 역산하는 처리는 없다.

## 09. 기존 함수 목록 / 계획·장소·정산

M은 `meetups/{meetupId}`다. 아래 표의 마지막 두 함수는 Cloud Scheduler가 매분 호출한다. 나머지는 인증이 필요한 Callable 함수다.

| 배포 함수 | 코드에서 처리하는 일 |
| --- | --- |
| `createPlanItem` | 호스트 또는 편집 권한이 있는 참가자가 M/planItems에 계획을 추가한다. 최대 100개다. |
| `updatePlanItem` | 편집 권한과 항목을 확인하고 계획 내용을 갱신한다. |
| `deletePlanItem` | 편집 권한을 검사한 뒤 지정한 계획 항목을 삭제한다. |
| `reorderPlanItems` | 항목 ID 목록을 검증하고 새 표시 순서를 일괄 저장한다. |
| `setPlanItemStatus` | 약속 참가자가 계획 항목의 진행 상태를 변경한다. |
| `createExpense` | 결제자와 분담자가 참가자인지 확인한 뒤 M/expenses에 지출을 저장한다. |
| `updateExpense` | 지출 작성자가 금액과 분담 정보 등을 수정한다. |
| `deleteExpense` | 원래 작성자가 지출을 삭제한다. |
| `calculateSettlementResult` | 참가자와 지출을 읽어 엔화 정산액을 계산한다. 송금은 수행하지 않는다. |
| `searchPlaces` | 검색어와 선택적 기준 위치를 받아 장소 공급자에게 후보를 요청한다. |
| `saveOrigin` | 본인 출발지를 M/privateOrigins에 저장하고 참가자 문서에 입력 여부와 장소 이름을 반영한다. |
| `getOriginCollectionStatus` | 출발지 수집 현황을 집계하고 응답에는 본인의 출발지 이름만 표시한다. |
| `beginLocationSelection` | 약속 상태를 확인한 뒤 장소 선택 단계로 전환한다. |
| `getMeetingPointRecommendations` | 참가자의 출발지와 활동 선택을 반영해 만날 장소의 순위를 계산한다. |
| `confirmMeetingPlace` | 선택한 장소를 M에 저장하고 계획 상태를 갱신한다. |
| `calculateRoutes` | 참가 권한을 검사한다. 현재 소스에서 출발 시각 기능이 꺼져 있어 failed-precondition을 반환한다. |
| `sendDepartureNotifications` | 출발 알림 예약 함수다. 스케줄러는 켜져 있으며 현재 소스는 발송 전에 종료한다. |
| `sendMeetupReminders` | 도래한 작업을 최대 100건씩 읽고 기기와 일정을 재확인해 FCM으로 발송한다. |

> 이전 약속 서비스의 장소 상세 조회 함수 `getPlaceDetails`는 운영에 배포되지 않아 56개 집계에서 제외했다. DiaryRoll의 장소 입력과 사진 위치 조회는 이 함수를 사용하지 않는다.

## 10. 기존 함수 목록 / 계정·방·관계

아래 18개는 모두 인증이 필요한 Callable 함수다. U는 `users/{uid}`, R은 `rooms/{roomId}`, M은 `meetups/{meetupId}`다. 약속 서비스에서 집계한 관계와 DiaryRoll의 친구 목록은 독립적이다.

| 배포 함수 | 코드에서 처리하는 일 |
| --- | --- |
| `saveProfile` | U에 이름과 계정 유형을 저장한다. 등록 회원으로 바뀌는 시점에 과거 관계를 보완한다. |
| `saveDefaultOrigin` | 본인의 기본 출발지를 U에 저장한다. |
| `createRoom` | 방과 초대 코드를 만들고 개설자를 R/members에 등록한다. |
| `joinRoom` | 초대 코드로 방을 찾아 본인을 멤버로 등록한다. |
| `getRoomInvitePreview` | 방에 들어가기 전 초대 대상 방의 요약을 확인한다. |
| `getMyRooms` | 본인의 방 소속 정보를 기준으로 참여 중인 방을 모은다. |
| `getRoomDetail` | 방 구성원과 연결된 약속 정보를 조회한다. |
| `deleteRoom` | 방을 삭제하고 연결된 약속에서 roomId를 제거한다. 약속 이력은 남긴다. |
| `getMeetupRelationships` | 특정 약속의 참가자들과 본인의 관계 정보를 조회한다. |
| `getMyRelationships` | U/relationships에서 회원별 공동 약속 이력을 최근순으로 조회한다. |
| `getFriendHistory` | 특정 친구와 함께 참석한 약속과 완료 횟수, 방문 장소를 모은다. |
| `getMyTravelTimeline` | 완료된 약속의 장소를 시간순으로 구성한다. |
| `getMeetupMemories` | M/memories에서 해당 약속 참가자들의 회고를 최신순으로 최대 100건 읽는다. |
| `saveMeetupMemory` | 완료한 약속의 등록 회원이 본인의 회고를 최대 280자로 한 건 저장한다. |
| `deleteMeetupMemory` | 해당 약속 참가자가 본인 명의의 회고만 지운다. |
| `registerPushToken` | U/devices/default에 FCM 기기 토큰과 플랫폼을 저장한다. |
| `registerDeviceToken` | 해당 약속의 참가자인지 먼저 확인한 뒤 기본 기기 토큰을 저장한다. |
| `setMeetupReminderPreference` | 사용자별 알림 수신 여부를 저장하고 해당 약속의 리마인더를 재구성한다. |

> `meetupReminderPreferences`는 수신 설정, `meetupReminders`는 약속 24시간·1시간·10분 전 중 아직 남은 작업을 담는다. `departureNotifications`는 출발 시각용 별도 작업이다.

## 11. 검증 결과와 점검 순서

### 어디까지 확인했나

| 근거 | 확인한 내용 |
| --- | --- |
| Cloud Functions · Cloud Scheduler | 프로젝트 `aimasho`에서 이름·상태·트리거·런타임을 조회하고 함수 이름을 소스와 비교했다. 기존 예약 작업 두 개는 모두 ENABLED다. |
| Cloud Monitoring | `run.googleapis.com/request_count`를 리전, 서비스, HTTP 응답 등급별로 집계했다. 1시간과 24시간 단위로 각각 집계해 합계가 일치했다. |
| Firestore · Firebase Rules | 데이터베이스 위치·최상위 컬렉션 이름·색인·TTL을 조회하고 운영 규칙과 로컬 파일의 내용을 대조했다. 사용자 문서 본문과 비밀 키는 수집하지 않았다. |
| 로컬 검사 | TypeScript 빌드와 ESLint 검사 통과. Vitest 13개 파일에서 60개 테스트를 통과했다. |
| 에뮬레이터 | `demo-aimasho-e2e`에서 17개 시나리오가 통과했다. 직접 초대, 다인 링크, 권한, 편집 충돌, 삭제 후 지연 업로드, 알림 등록 및 모의 APNs 전송을 포함한다. |

### 증상별로 먼저 확인할 곳

| 증상 | 확인 순서 |
| --- | --- |
| 초대를 열 수 없음 | 401이면 로그인 상태를 확인한다. 410이면 만료·구형 링크 사용 여부와 앨범 삭제를, 429이면 정원·초대 예약 인원·분당 한도를 살핀다. |
| 사진이나 편집이 반영되지 않음 | 403이면 멤버·작성자 권한, 409이면 최신 revision, 413이면 요청과 파일 크기를 본다. 네트워크가 끊겼다면 기기에 남은 미전송 편집을 확인한다. |
| 공동 일기가 복구되지 않음 | 로그인 UID와 복구 목록을 대조한 뒤 각 일기의 멤버십을 확인한다. 410의 album-deleted는 삭제가 확인된 이전 멤버에게 반환된다. |
| 한마디 알림이 오지 않음 | 다른 계정에서 새 항목을 추가했는지, 기기 권한·환경·등록 상태, 작업 생성, 트리거 실행, APNs 응답 순으로 확인한다. 테스트 기기에서 수신 여부를 따로 검증한다. |

### 구현 위치

공동 일기는 `functions/src/diary/`의 `service.ts`, `domain.ts`, `activity.ts`, `apns.ts`에 있다. 앱의 `Aimasho/Sharing/`에서 인증·복구·동기화·알림을 처리한다. 약속 서비스는 `functions/src/index.ts`와 `functions/src/social/service.ts`에 있다.

> 함수별 설명은 현재 저장소 소스 기준이다. 운영 버전과 소스 전체의 일치 여부는 확인하지 않았다. 운영 함수를 모두 직접 실행하거나 실제 기기로 푸시를 수신하는 검사는 하지 않았다.
