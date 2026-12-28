# DiaryRoll 데이터베이스와 ERD

개인 일기는 앱 안에 저장한다. **공동 일기만** 생성하거나 참여한 계정끼리 사진과 장면을 동기화한다. 홈에서 사진을 찍거나 개인 일기에 친구를 태그해도 사진을 전송하지 않는다.

이 문서는 저장소의 Swift 모델, Firebase 함수, 규칙을 기준으로 한다. [운영 데이터 구조와 함수 목록](./firebase-operations.md)에서 실제 배포 상태와 요청 통계를, [공동 일기 가이드](./shared-diaries.md)에서 실행과 연결 설정을 확인할 수 있다.

> 일기 한 권의 `place`는 빌드 11부터 지원한다. `photos[].place`와 `scenes[].pagePlaces`는 빌드 14에서 추가했고 운영 `sharedDiary`에 반영했다.

2026년 12월 17일에 Firebase 프로젝트 `aimasho`의 `sharedDiary` 함수와 Firestore 규칙을 확인했다. 임시 익명 계정 두 개로 일기 생성, 초대 발급, 미리보기, 참여, 한마디 좌표 저장과 다른 계정에서의 조회를 검증했다. 검사에 사용한 계정과 문서는 모두 삭제했다.

같은 날 Firebase Authentication에서 익명 인증을 유지하고 Apple 제공자의 iOS 번들 ID로 `app.aimasho.diary`를 등록했다. 두 제공자가 활성화된 것을 조회했다. UID 유지, 다른 기기에서의 복구와 중복 연결 거절은 로컬 Firebase 에뮬레이터에서 테스트용 Apple 인증 정보로 확인했다. 실제 Apple 인증과 기기 서명은 [TestFlight 점검 절차](./testflight.md)를 따른다.

| 확인할 내용 | 기준이 되는 데이터 |
| --- | --- |
| 누가 이 일기를 볼 수 있나 | Firebase Auth의 `uid`와 `sharedDiaries/{id}.members` |
| 누가 사진이나 한마디를 바꿀 수 있나 | 항목의 `uid`와 요청자의 인증된 `uid` |
| 어느 시간과 페이지에 사진이 보이나 | 일기 ID, `minute`, 같은 시간대 안의 정렬 순서 |
| 왜 같은 친구의 일기가 모이나 | 공동 일기의 UID와 기기의 친구 번호를 연결한 `sharing.people` |
| 어떤 내용이 아직 전송되지 않았나 | 기기의 현재 일기와 마지막 서버 상태인 `sharing.base`의 차이 |

## 1. 공동 일기

### 논리 ERD

아래의 키는 상위 일기나 장면 안에서 해석한다. `PK`는 해당 범위의 식별자이고 `FK`는 앱과 함수가 확인하는 참조다. Firestore에서는 참여자, 사진 정보, 장면을 한 문서에 배열로 저장한다.

```mermaid
erDiagram
    Diary ||--|{ Member : "참여자"
    Diary ||--o{ Invite : "초대 링크"
    Diary ||--o| DiaryRequest : "직접 초대 대기 명단"
    Diary ||--o{ Photo : "사진 정보"
    Diary ||--o{ Scene : "시간대"
    Photo |o--|| Image : "파일 또는 삭제 기록"
    Scene ||--o{ Note : "한마디"
    Scene ||--o{ Sticker : "스티커"
    Diary {
        string id PK
        string owner FK
        string title
        string place "선택"
        int date
        string dayZone
        int revision
    }
    Member {
        string uid PK
        string name
    }
    Invite {
        string tokenHash PK
        string id FK
        string issuer FK
        timestamp expiresAt
        boolean reusable
        string acceptedBy FK
    }
    DiaryRequest {
        string id PK, FK
        string[] recipients
        timestamp expiresAt
        map[] earlierExpirations "선택"
    }
    Photo {
        string id PK
        string uid FK
        int minute
        string place "선택"
    }
    Image {
        string photoID PK
        bytes jpeg
        string deletedBy
    }
    Scene {
        int hour PK
        string title
        string[] photoOrder
        map pagePlaces "페이지 번호별 장소 이름"
    }
    Note {
        string id PK
        string uid FK
        string body
        int page
        double x
        double y
    }
    Sticker {
        string id PK
        string kind
        double x
        double y
    }
```

한 일기에는 만든 사람을 포함한 참여자 1~8명이 있다. `Diary.owner`와 `Invite.issuer`는 만든 사람의 UID다. `Photo.uid`와 `Note.uid`는 각 항목의 작성자다. 계정의 UID로 참여 여부를 판단하므로 이름이 같아도 다른 계정이면 구분된다. 한 계정이 여러 일기에 참여할 수 있다.

### Firestore 문서 경로

| 경로 | 문서 ID | 실제 저장값 |
| --- | --- | --- |
| `sharedDiaries/{id}` | 대문자 UUID | 활성 앨범은 `id`, `owner`, `title`, `date`, `dayZone`, `revision`, `members[]`, `photos[]`, `scenes[]`을 저장한다. 장소를 지정하면 `place`를 추가한다. 앨범 삭제 후에는 `deleted: true`, `ownerHash`, `memberHashes[]`만 남긴다. |
| `sharedDiaries/{id}/images/{photoID}` | 사진 UUID | 활성 앨범에서 유효한 사진은 `jpeg: Bytes`, 개별 삭제 후에는 `deletedBy: String` 하나만 유지 |
| `sharedDiaryInvites/{tokenHash}` | 원본 토큰의 SHA-256 해시를 16진수로 표현한 값 | `id`는 일기 UUID, `issuer`는 발급자 UID, `expiresAt`은 Timestamp, `reusable`은 여러 명 참여 가능 여부다. 이전 1인용 링크에만 사용 후 `acceptedBy`가 생긴다. |
| `sharedDiaryRequests/{id}` | 공동 일기 UUID | `recipients[]`는 직접 초대한 친구들의 UID 목록이다. `expiresAt`은 가장 늦은 만료 시각이며, 더 일찍 만료되는 초대만 `earlierExpirations[]`에 `uid`와 `expiresAt`을 함께 기록한다. 만료 시각은 모두 Firestore Timestamp다. |
| `sharedDiaryDevices/{installationHash}` | 앱 설치 UUID의 SHA-256 해시 | 인증된 계정의 UID 해시, APNs 기기 토큰, 언어, 환경, 갱신 시각을 저장한다. 알림 해제 또는 로그아웃 시 해당 설치의 등록을 해제한다. |
| `sharedDiaryActivity/{id}-{revision}` | 일기 UUID와 변경 번호 | 새 사진·한마디·스티커의 종류, 시간대, 페이지, 수신자 UID 해시를 저장한다. 사진 알림에는 `photoID`를 추가한다. 전송 함수가 현재 참여자와 등록 기기를 확인하며 처리 완료 후 문서를 삭제한다. |
| `sharedDiaryHistory/{uidHash}` | 알림을 보는 계정 UID의 SHA-256 해시 | 앱 내 알림 목록 `items[]`과 항목 중 가장 늦은 만료 시각 `expiresAt`(Firestore Timestamp)을 저장한다. |
| `sharedDiaryAvatars/{uidHash}` | UID의 SHA-256 해시를 16진수로 표현한 값 | `avatar.preset`에 그림 12종 중 하나의 ID 또는 `avatar.jpeg`에 Base64로 인코딩한 160 × 160픽셀 JPEG를 보관한다. 인코딩 전 최대 24,000바이트다. |
| `sharedDiaryQuotas/{uidHash}` | UID의 SHA-256 해시를 16진수로 표현한 값 | `minute`은 Unix 시간을 분으로 나눈 정수, 각 요청 이름은 해당 분의 호출 횟수 |

`photoID`, `tokenHash`, `uidHash`는 경로에서 얻는다. 활성 일기 문서는 자신의 ID를 필드로도 보관한다. 사진 파일은 Firestore의 하위 문서에 저장하며 HTTP 전송 시 Base64로 인코딩한다. 사진 메타데이터를 조회해도 모든 JPEG가 함께 전송되지는 않는다.

| 필드 | 단위와 제약 |
| --- | --- |
| `date`, `dayZone` | Unix 초 정수와 시간대 식별자. 일기가 속한 달력 날짜를 유지한다. |
| `place` | 일기 한 권의 장소 이름. 일기·사진·페이지 모두 이름 한 줄만 저장한다. 앞뒤 공백을 뺀 80자 이내이며 요청 값은 UTF-8 기준 최대 512바이트다. 장소가 없으면 필드를 생략한다. |
| `revision` | 생성 직후 1이다. 일기 문서를 갱신할 때 증가한다. 초대장만 발급할 때는 유지한다. |
| `members[].name` | 공동 일기를 만들거나 참여한 시점의 계정 표시 이름 또는 게스트가 직접 입력한 이름. 앱 입력은 12자, 서버는 30자까지 허용한다. 이후 표시 이름을 바꿔도 이 값은 유지된다. |
| `photos[].minute` | 촬영 기기의 자정부터 지난 분을 나타내는 0~1439 정수. 공동 일기 한 권에 200장까지 저장한다. |
| `photos[].dayOffset`, `scenes[].dayOffset` | 일기의 시작일에서 촬영일까지 달력으로 센 일수다. 생략 또는 0은 시작일, 1은 다음 날, −1은 전날이다. 일기 날짜를 바꾸면 일수 차이를 유지해 각 날짜가 함께 이동한다. |
| `photos[].place` | 해당 사진의 장소 이름. 시각이나 배치를 바꿔도 같은 사진 ID에 남는다. |
| `scenes[].hour` | 0~23 정수. 제목, 한마디, 스티커, 사진 배치, 페이지 장소가 모두 비면 해당 장면을 제거한다. 사진만 있는 시간도 표시한다. |
| `scenes[].pagePlaces` | 같은 시간대의 페이지 번호를 키로 하는 선택적 맵이다. 키는 `"0"`~`"49"`이고 첫 페이지는 `"0"`이다. 빈 이름과 빈 맵은 저장하지 않는다. |
| `scenes[].photoOrder` | 배치를 변경한 시간대의 사진 UUID 목록. 같은 일기와 시간대에 속한 서로 다른 사진 2~200장만 허용한다. 구버전이 이 값을 생략해도 기존 배치를 보존한다. 사진을 삭제하거나 다른 시간대로 옮기면 해당 ID를 빼고 두 장 미만이면 목록을 없앤다. |
| `title`, `scenes[].title` | 서버 기준 각각 60자까지. 장면 제목은 비워 둘 수 있다. |
| `scenes[].notes[]` | 시간당 32개, 본문 56자까지. `page`는 0~49이며 생략하면 첫 페이지에 표시한다. `x`, `y`는 0~1 사이의 상대 좌표로 둘 다 저장하거나 둘 다 생략한다. |
| `scenes[].stickers[]` | 시간당 32개. `kind`는 허용된 8종 중 하나이고 `x`, `y`는 0~1 사이의 상대 좌표다. 같은 시간대의 모든 페이지에 적용한다. |

서버는 제목·이름·한마디의 입력을 각각 512바이트로 제한하고 앞뒤 공백을 제거한다. HTTP 요청 본문은 2,000,000바이트, 일기 데이터는 서버가 JSON으로 크기를 검사할 때 800,000바이트, JPEG는 한 장에 700,000바이트까지 허용한다. JPEG 한 변은 최대 4,096픽셀이다.

### 촬영 시각과 한마디 배치

앱에서 날짜와 시간대를 구분하는 키는 `dayOffset * 24 + floor(minute / 60)`이다. 서버는 날짜 차이와 시각을 각각 저장한다. 예를 들어 첫날 00:57과 00:58의 키는 0, 다음 날 00:32의 키는 24다. 달력 날짜로 계산하므로 일광 절약 시간의 영향을 받지 않는다.

기본 배치는 촬영 날짜와 시각순이다. 사용자가 사진 위치를 바꾼 시간대에서는 `photoOrder` 순서로 놓고 목록에 없는 사진을 촬영 시각순으로 뒤에 붙인다. 이 순서에서 첫 사진을 0번으로 세어 `page = floor(index / 4)`를 계산한다. 사진에는 페이지 번호를 따로 저장하지 않는다.

| 같은 일기에 들어온 사진 | 표시 위치 |
| --- | --- |
| 12시 10분, 12시 20분, 12시 42분, 12시 45분 | 12시 첫 페이지 |
| 12시 59분 | 12시 두 번째 페이지 |
| 13시 1분 | 13시 첫 페이지 |

한마디는 장면의 페이지에 붙는다. 사진의 시각을 바꿔도 한마디는 원래 시간대에 남는다. 사진이 줄어 페이지가 사라지면 남은 마지막 페이지에서 한마디를 보여 준다. 위치 정보가 없는 이전 한마디는 기본 위치에 놓는다.

페이지의 핀에서 사진의 장소 이름을 선택하면 그 시점의 이름을 복사한다. 사진 ID와 연결하지 않는다. 페이지 전체를 지우면 앱이 뒤 페이지의 장소를 한 칸씩 앞당긴다. 서버는 사진을 옮기거나 삭제할 때 페이지 장소를 임의로 바꾸지 않는다. 앱이 바뀐 맵을 별도 `edit` 요청으로 보낸다.

## 2. 인증과 접근 권한

개인 일기는 로그인 없이 사용할 수 있다. 공동 일기는 Firebase 익명 인증 또는 Apple 로그인으로 발급받은 ID 토큰을 HTTPS 요청에 첨부한다. 서버는 토큰의 유효성과 취소 여부를 확인한다.

### 계정 연결과 새 기기 복원

```mermaid
erDiagram
    FirebaseUser ||--o| AppleProvider : "연결"
    FirebaseUser ||--o| UserProfile : "본인만 접근"
    FirebaseUser ||--o| Avatar : "본인이 설정"
    FirebaseUser ||--o{ Member : "참여"
    Diary ||--|{ Member : "권한 확인"
    FirebaseUser {
        string uid PK
        string displayName
    }
    AppleProvider {
        string providerUID PK
    }
    UserProfile {
        string uid PK
        array diaryBookIDs
    }
    Avatar {
        string uidHash PK
        map avatar
    }
    Member {
        string uid FK
        string name
    }
    Diary {
        string id PK
    }
```

- **표시 이름**은 Apple로 가입하거나 로그인한 뒤 본인이 정한다. 계정에 이름이 없을 때만 입력을 요청하고 설정에서 변경할 수 있다. Firebase Auth의 `displayName`에 저장하며 새로 만들거나 참여하는 일기의 `members[].name`에 자동으로 반영한다.
- **프로필 아이콘**은 인증된 UID마다 최대 하나를 보관한다. 일기 문서에는 복사하지 않는다. 아이콘을 바꾸거나 지우면 기존 일기에서도 다음 조회에 반영되며 일기의 `revision`은 유지된다.
- **기존 기기에서 처음 연결**하면 동의를 받고 익명 계정의 ID 토큰과 Apple 인증 정보를 Firebase에 전달한다. 반환된 UID가 기존 공동 일기의 UID와 일치해야 키체인을 갱신한다. 이미 다른 계정과 연결된 경우 자동으로 계정을 바꾸지 않는다.
- **새 기기에서 로그인**하면 본인의 `users/{uid}.diaryBookIDs`에 있는 공동 일기 UUID를 조회한다. 기기에 이미 있던 공동 일기도 같은 UID인지 확인하고 Firestore 배열에 중복 없이 추가한다. 기존 프로필 필드, 사진, 일기 내용은 이 작업에서 변경하지 않는다. 앱은 목록을 한 계정당 1,024개까지 처리한다.
- **복구할 때** 일기마다 `sharedDiary.read`의 참여 권한과 응답의 UID를 확인한다. 목록에 ID가 있어도 참여자가 아니면 가져올 수 없다. 한 번에 10권씩 확인하고, 남은 일기는 설정에서 다시 불러온다. 저장되지 않은 개인 일기나 Apple에 연결하지 않은 익명 계정은 이 방법으로 복구할 수 없다.
- **접근 철회와 로그아웃**을 구분한다. Apple이 권한 철회를 확인하면 갱신 토큰을 무효화하고 공동 일기를 숨긴다. 다시 인증할 때 원래 UID를 확인한다. 사용자가 직접 로그아웃하면 미전송 편집이 없는지, 원격 목록에 공동 일기가 등록됐는지 확인하고 기기의 공동 일기 사본을 제거한다. 개인 일기와 기기별 장식 설정은 남긴다.

[Apple 인증 요청](../Aimasho/Sharing/AppleLogin.swift) · [계정 전환](../Aimasho/Sharing/DiaryAccount.swift) · [복구 목록](../Aimasho/Sharing/DiaryDirectory.swift) · [설정 및 배포](./testflight.md)

[Firestore 규칙](../firebase/firestore.rules)은 공동 일기 경로에 클라이언트의 직접 읽기·쓰기를 허용하지 않는다. 앱은 `asia-northeast1` 리전의 HTTPS 함수 `sharedDiary`를 호출한다. 함수가 요청자와 해당 일기의 관계를 확인하고 Admin SDK로 읽고 쓴다.

| 요청 | 허용 대상 | 데이터 변경 |
| --- | --- | --- |
| `avatar` | 인증된 본인 | 본인 아이콘을 조회한다. 설정하지 않았으면 `null`을 반환한다. |
| `setAvatar` | 인증된 본인 | 본인 아이콘만 저장한다. `avatar`가 `null`이면 문서를 삭제한다. |
| `avatars` | 해당 일기 참여자 | 일기 ID로 참여 권한을 확인한 뒤 참여자의 UID와 아이콘을 조회한다. |
| `notifications` | 인증된 본인 | 설치 ID의 해시로 APNs 기기를 등록한다. `device: null`이면 현재 본인 소유인 등록만 해제한다. |
| `create` | 인증된 사용자 | 만든 사람을 첫 참여자로 등록한다. `friends`가 있으면 같은 트랜잭션에서 직접 초대 명단도 만든다. |
| `updateAlbum` | 일기를 만든 사람 | 최신 `revision`을 확인하고 `title`, `date`, `dayZone`, `place`를 갱신한다. `place`를 생략하면 기존 장소를 유지하고 빈 문자열을 보내면 삭제한다. 값이 그대로면 버전도 유지한다. |
| `deleteAlbum` | 일기를 만든 사람 | 최신 `revision`을 확인하고 앨범과 초대를 무효화한 뒤 이미지와 초대 문서를 정리한다. |
| `invite` | 일기를 만든 사람 | 초대 문서를 발급한다. |
| `inviteFriends` | 일기를 만든 사람 | 기존 일기에 친구를 추가 초대하고, 기존 초대를 포함한 유효한 대기 명단 `recipients[]`를 반환한다. 일기의 `revision`과 `members[]`는 유지한다. |
| `preview` | 유효한 초대 링크를 연 인증 사용자 | 일기 ID, 제목, 인원수, 본인 참여 여부, 사용 여부, 만료 시각만 돌려준다. 참여자는 바뀌지 않는다. |
| `join` | 유효한 링크를 사용한 계정 | 한 트랜잭션에서 정원과 예약 인원을 확인하고, 인증된 UID와 본인이 정한 이름을 참여자 목록에 추가한다. |
| `pending` | 만든 사람 | 직접 초대한 친구 중 응답 대기 중인 계정 목록만 반환한다. |
| `inbox` | 인증 사용자 | 본인이 초대받은 일기 ID, 제목, 초대한 사람의 표시 이름, 만료 시각을 반환한다. |
| `activity` | 인증된 본인 | 현재 볼 수 있는 초대·사진·반응 알림을 최신순으로 최대 50건 반환하고 만료되거나 열람 권한이 없는 기록을 정리한다. |
| `accept`·`decline` | 직접 초대받은 계정 | 본인의 초대만 수락하거나 거절한다. 수락 시에만 참여 권한을 얻는다. |
| `read`, `image` | 해당 일기 참여자 | 전체 일기 정보 또는 요청한 JPEG 한 장을 조회한다. |
| `add` | 해당 일기 참여자 | 인증 UID를 작성자로 지정하고 선택한 `place`를 사진에 저장한다. 같은 사진 ID의 재시도는 기존 장소를 덮어쓰지 않는다. |
| `retime` | 사진 작성자 | `minute`과 선택적 `dayOffset`, `place`를 보낸다. 날짜 생략은 유지, 0은 시작일로 복귀다. 장소 생략은 유지, 빈 문자열은 삭제다. 날짜·시각·장소 중 하나라도 바뀌면 `revision`을 올린다. |
| `remove` | 사진 작성자 | 사진과 그 사진에 저장한 장소를 삭제한다. |
| `edit` | 해당 일기 참여자 | 최신 `revision`으로 장면 제목, 스티커, 사진 배치와 페이지 장소를 편집한다. `scene.pagePlaces`를 생략하면 유지하고, 보내면 그 시간대의 맵을 교체한다. `{}`는 전체 삭제다. 한마디는 본인 것만 수정·이동·삭제할 수 있다. |

호출 한도는 UID별로 매분 새로 계산한다. `create`·`deleteAlbum` 각각 12회, `invite`·`inviteFriends`·`setAvatar` 각각 20회, `inbox`·`activity`·`accept`·`decline`·`join`·`updateAlbum`·`notifications` 각각 30회, `pending`·`preview`·`add`·`avatar` 각각 60회, `read`·`retime`·`edit`·`avatars` 각각 120회, `image`·`remove` 각각 240회다. 문서 접근 권한을 검사하기 전에 요청 횟수를 집계하므로 거절된 요청도 포함될 수 있다.

### 앨범 설정과 삭제

- 앨범 수정·삭제 요청의 `revision`이 현재 버전과 다르면 서버는 HTTP 409를 반환한다. 앱은 최신 상태를 다시 읽고 변경이나 삭제를 자동으로 재시도하지 않는다. 만든 사람의 기기에 미전송 편집이 있으면 삭제를 보류한다.
- 서버는 한 트랜잭션에서 앨범 문서를 삭제 기록으로 교체하고 참여자의 `users/{uid}.diaryBookIDs`에서 해당 ID를 뺀다. 만든 사람과 참여자 UID의 SHA-256 해시를 남겨 이전 참여자를 식별하고 같은 ID의 재생성을 막는다. 이후 하위 이미지와 초대 문서를 일괄 삭제한다. 정리가 중단되면 만든 사람이 같은 요청으로 이어서 정리할 수 있다.
- 삭제된 앨범 조회 시 이전 참여자는 HTTP 410 `album-deleted`, 외부인은 HTTP 403을 받는다. 앱은 동기화 중 `album-deleted`를 확인하면 기기의 공동 일기를 제거하고, 전송하지 못한 본인 사진·한마디와 새로 편집한 장면 내용은 별도 개인 일기에 보관한다.

### 초대장의 수명

1. 만든 사람이 초대 화면을 열면 앱이 링크를 준비한다. 서버는 32바이트 난수로 43자 토큰을 만들고 해시로 문서를 찾는다. QR과 링크는 같은 HTTPS 주소를 쓴다. 주소의 # 뒤에 있는 토큰은 Hosting 요청에 포함되지 않는다. 베타 설치 그룹 코드는 앱에서 참여를 요청하기 전에 분리한다. 앱은 실행 중에만 원본 토큰을 보관하며 화면을 다시 열 때 기존 링크가 유효한지 확인한다.
2. `preview`의 `joined`는 요청자의 기존 참여 여부다. `redeemed`는 구형 1인용 초대의 `acceptedBy`가 있는 경우에만 참이다. 여러 명이 참여할 수 있는 링크는 사용 후에도 거짓이다. `memberCount`는 만든 사람을 포함한 인원수이고 `expiresAt`은 Unix 초다. 이 단계에서는 사진, 한마디, 참여자 이름을 보내지 않는다.
3. 참여 중인 사용자는 유효한 링크를 열면 바로 일기로 이동한다. 앱이 `reusable: true`로 요청한 링크는 여러 계정이 사용할 수 있다. 정원은 만든 사람과 초대 대기 중인 친구를 포함해 8명이다. 이전 앱에서 발급한 1인용 링크는 첫 사용 후 `acceptedBy`에 UID를 기록하고 발급자와 해당 사용자만 미리 볼 수 있다.
4. 링크는 발급 후 24시간이 지나면 만료된다. 만료된 링크의 미리보기와 참여 요청은 HTTP 410을 반환한다. 이미 참여한 사람의 일기 열람 권한은 유지된다. 만료 문서의 물리적 삭제는 별도 TTL 설정이 필요하다.

링크로 참여하면 이전 사진도 볼 수 있어 함께할 친구에게만 링크를 보낸다.

### 친구 목록에서 직접 초대하기

친구별 사진첩이나 새 공동 일기에서 보낼 때는 `create`에, 기존 일기에 추가로 보낼 때는 `inviteFriends`에 대상 일기의 `id`와 `friends` 배열을 넣는다. `inviteFriends`는 빌드 13에서 사용하며, 2026년 12월 27일 운영 `sharedDiary` 함수에 반영했다.

1. 앱은 친구마다 `uid`와 두 계정이 함께 참여한 공동 일기의 `sourceID`를 보낸다. 한 요청에 서로 다른 계정을 1~7명 지정할 수 있다. 새로 초대할 친구마다 서버에서 해당 일기의 두 계정이 모두 참여자인지 확인한다. 확인에 실패하거나 정원을 넘으면 명단 전체를 그대로 둔다.
2. 서버는 이미 참여한 사람과 유효한 초대를 받은 사람을 건너뛴다. 새 초대마다 발송 시점부터 24시간 동안 한 자리를 예약한다. 여러 번 요청해도 기존 초대의 기한이 늘어나지 않는다.
3. [만료 처리 코드](../functions/src/diary/invitations.ts)는 UID별로 `earlierExpirations`에 기록된 시각을 우선하고, 없으면 문서의 `expiresAt`을 사용한다. 한 번에 보낸 초대와 이전 문서는 공통 시각만 있어도 유효하다. `inbox`는 받는 사람의 만료 시각을 Unix 초로 반환한다. `pending`에는 유효한 계정만 포함한다.
4. 수락하거나 같은 계정으로 링크를 통해 먼저 참여하면 대기 명단에서 빼고 참여자로 등록한다. 거절하면 자리만 반환한다. 남은 초대가 없거나 앨범을 삭제하면 대기 문서를 지운다. 만료된 항목은 다음 수신함 조회 등에서 정리될 수 있다. 현재 API는 참여자 강퇴와 참여 철회를 지원하지 않는다.

### 앱 내 알림 기록

[알림 기록 코드](../functions/src/diary/history.ts)는 초대·응답·참여·사진 추가·반응을 처리하는 트랜잭션에서 계정별 기록을 갱신한다. 푸시 전송 대기열과 별도로 관리한다. 항목에는 알림 ID, 종류, 생성 시각, 일기 ID, 상대방 UID 해시를 기록한다. 필요할 때만 친구 관계를 확인할 일기 ID(`sourceID`), 초대 만료 시각, 시간대와 페이지를 추가한다. 제목, 이름, 한마디 본문, 사진 파일, 초대 토큰은 복사하지 않는다.

사진 알림은 업로드 시점에 참여 중인 다른 계정에만 기록한다. 각 수신자의 기록에서 같은 사람이 같은 일기에 올린 사진이 첫 업로드부터 90초 이내에 연속으로 들어오면 한 건으로 묶는다. 묶음에는 첫 업로드 시각(`startedAt`)과 사진 ID 목록(`photoIDs`, 최근 업로드순 최대 200개)을 저장한다. 사진을 추가할 때마다 알림 ID와 생성 시각을 갱신한다. 조회할 때 현재 사진 목록과 대조해 모두 삭제된 묶음은 제외한다.

운영 서버는 수신자별로 새 묶음이 시작될 때만 첫 사진의 ID를 넣어 푸시를 예약한다. 묶음 도중에 참여한 친구에게는 참여 후 처음 올라온 사진부터 알린다. 같은 사진 ID로 업로드를 재시도하거나 촬영 시각·장소·배치를 바꾸거나 삭제하면 새 푸시가 생기지 않는다.

`activity` 조회 때마다 일기의 현재 참여자와 초대 상태를 확인해 제목과 이름을 채운다. 보낸 초대와 거절 기록은 두 사람이 `sourceID`의 일기에 여전히 함께 참여할 때만 초대를 보낸 사람에게 보여 준다. 이전 초대 등 발송 기록에 `sourceID`가 없는 경우에는 거절 기록을 만들지 않는다. 삭제한 일기나 권한이 사라진 항목은 조회할 때 기록에서 뺀다.

계정별 최신 50건까지 유지하며 각 항목은 생성 후 30일, 응답 대기 중인 초대는 해당 초대 기한에 만료된다. 기록을 읽거나 쓸 때 만료 항목을 빼고 남은 항목이 없으면 문서를 지운다. 이후 접근이 없는 문서까지 자동으로 삭제하려면 `sharedDiaryHistory.expiresAt`에 Firestore TTL 정책을 별도로 설정해야 한다.

[앱의 읽음 표시](../Aimasho/Sharing/DiaryNotifications.swift)는 기기 내 `UserDefaults`의 `diary.activity.read.{uid}`에 계정별로 최대 200개 ID를 저장한다. 받은 초대는 일기 ID와 만료 시각을 조합해 같은 초대의 중복을 막고 재초대를 구분한다. 서버나 다른 기기로 읽음 상태를 전송하지 않는다.

## 3. 기기 저장과 동기화

```mermaid
erDiagram
    DiaryArchive ||--o{ DiaryBook : "books"
    DiaryBook ||--o{ DiaryPhoto : "photos"
    DiaryBook ||--o{ DiaryScene : "scenes"
    DiaryBook ||--o| SharedBinding : "sharing"
    DiaryScene ||--o{ DiaryNote : "notes"
    DiaryScene ||--o{ DiarySticker : "stickers"
    SharedBinding ||--|| SharedSnapshot : "base"
```

| 저장 위치 | 구조와 역할 |
| --- | --- |
| Application Support의 `Aimasho/diaries.json` | `DiaryArchive` 안에 `books` 배열과 마지막 선택값 `activeID`를 보관한다. 저장할 때 JSON을 원자적으로 교체한다. |
| Application Support의 `Aimasho/Photos/{UUID}.jpg` | 위치 등 원본 메타데이터를 제거한 긴 변 최대 1,800픽셀의 사본이다. `DiaryPhoto.source`가 파일명 또는 예시 리소스 이름을 가리킨다. |
| UserDefaults | Apple 로그인 시 표시 이름을 UID별로 캐시하고 로그아웃할 때 해당 캐시를 삭제한다. `diary.sharing.nickname`은 게스트의 기본 이름이다. 공동 일기에서 받은 이름은 `diary.joinedPerson.{번호}`에 저장한다. 이전 버전에서 수동으로 지정한 `diary.person.{번호}`는 읽지 않는다. `diary.additionalPeople`에 기존 작성자 번호를 보관해 재사용을 막는다. `diary.pinnedCompanions`, `diary.language` 등 기기 설정도 보관한다. |
| Keychain | 앱과 서버 주소별로 Firebase 갱신 토큰을 보관한다. Apple 계정은 Firebase UID 및 Apple 사용자 식별자를 함께 기록한다. Apple ID 토큰과 nonce는 저장하지 않는다. 잠금 해제 시 해당 기기에서만 사용한다. |

### 기기와 서버의 차이

- `DiaryBook.date`는 Swift `Date`의 기본 JSON 인코딩을 쓴다. 기준일은 2001년 1월 1일 UTC다. 서버의 `date`는 1970년 기준 Unix 초이므로 숫자를 그대로 복사하면 날짜가 달라진다.
- 기기는 `scenes`를 시간별 사전으로, 서버는 `hour`가 있는 배열로 표현한다. `DiaryBook.sharing`이 없는 개인 일기와 예시 일기는 동기화 대상에서 제외한다.
- [사진 위치로 장소 채우기](./apple-native.md#데이터-보관)는 선택한 사진의 GPS 좌표를 0.01도 단위로 반올림해 Apple 지도에 도시 이름을 요청한다. 좌표는 일기 JSON, JPEG 사본, Firebase에 저장하지 않는다.
- `SharedBinding.userID`는 이 사본의 사용자 UID이고 `people`은 UID를 기기 내 정수로 변환한다. 본인은 0이다. 같은 UID로 다시 만난 친구는 기존 번호를 사용한다. 공동 일기의 참여자 이름은 해당 일기의 `sharing.base.members`에서 읽는다. `paperID`와 `isPick`은 서버에 보내지 않는다.
- `joinedFriends`는 현재 볼 수 있는 공동 일기의 참여자 중 본인을 제외한 계정으로 구성된다. 로그아웃하면 해당 계정의 친구 목록이 숨겨진다. 예시 인물과 이전 버전의 개인 일기에 남아 있는 작성자 정보는 참여 자격을 부여하지 않는다.
- 만든 사람의 기기에는 `sharing.pendingInvites`에 대기 중인 UID별 친구 번호 `person`과 표시 기한 `expiresAt`을 보관한다. 이 기한은 기기에서 추정한 값이다. 실제 초대 상태는 서버에서 확인한다. 수락 전에는 해당 일기의 `sharing.people`과 `sharing.base.members`에 추가하지 않는다.
- 친구별 사진첩은 공동 일기의 참여자, 만든 사람에게 보이는 초대 대기자, 개인 일기의 태그로 일기를 모은다. 한 명을 고르면 그 사람이 포함된 모든 일기를, 여러 명을 고르면 본인을 제외한 친구 구성이 정확히 일치하는 일기를 보여 준다. 사진을 복사하거나 열람 권한을 바꾸지 않는다.

### 동시 편집과 연결 끊김

1. 앱이 사진과 장면 편집을 우선 기기에 저장한다. `sharing.base`와 현재 일기를 비교하여 미전송 변경을 하나씩 보낸다. 생성, 초대, 첫 참여, 앨범 이름·날짜 변경과 전체 삭제에는 서버 연결이 필요하다.
2. 장면 편집 시 서버가 `revision` 불일치를 발견하면 HTTP 409를 반환한다. 앱은 최신 상태를 다시 받아 서로 다른 ID로 추가한 항목을 합친다. 기존 항목을 한쪽에서 지운 경우 삭제를 우선한다. 페이지 장소는 마지막 동기화 이후 바꾼 페이지에만 내 변경을 적용해 다른 페이지의 편집을 보존한다.
3. 전송 도중 응답이 사라지면 `submittedScene`과 `submittedRetime`을 이용해 실제 반영된 값을 다시 읽는다. 사진은 삭제가 확인될 때까지 `pendingPhotoRemovals`에 ID를 둔다. 서버의 삭제 기록은 지연된 재업로드로 사진이 되살아나는 일을 막는다.
4. 앱이 활성화되면 보관 목록 앞쪽의 공동 일기 최대 6권을 갱신한다. 열려 있는 공동 일기는 변경이 생기거나 15초가 지나면 응답하는 요청을 반복한다. 로컬 편집이 생기면 대기 중인 읽기를 취소하고 쓰기를 우선한다.

## 4. 기존 약속 서비스

기존 백엔드는 다음 구조를 유지한다. 사진 일기 앱은 이 경로의 방, 투표, 정산을 호출하지 않는다. 과거 기기 파일의 `DiaryBook.plan`에는 [ArchivedPlan](../Aimasho/Core/ArchivedPlan.swift)을 보존한다.

```mermaid
erDiagram
    Room ||--|{ RoomMember : "members"
    Room |o--o{ Meetup : "roomId"
    Meetup ||--|{ Participant : "participants"
    Meetup ||--o{ CandidateSlot : "candidateSlots"
    CandidateSlot ||--o{ Vote : "slotId"
    Participant ||--o{ Vote : "participantUid"
    Participant ||--o| Memory : "memories"
```

| Firestore 경로 | 보관 내용과 연결 |
| --- | --- |
| `users/{uid}` | 기존 `saveProfile` 함수가 인증 제공자에 따라 `ANONYMOUS` 또는 `REGISTERED`를 기록한다. 이 필드는 공동 일기 참여 권한 판정에 사용하지 않는다. |
| `users/{uid}/devices/default`, `users/{uid}/relationships/{otherUid}` | 알림 기기 정보와 등록 사용자 간 공동 약속 횟수를 보관한다. |
| `rooms/{roomId}`, 하위 `members/{uid}` | 방 이름, 소유자, 방 초대 코드와 멤버 역할을 보관한다. 방 삭제 시 약속 이력을 유지한다. |
| `meetups/{meetupId}`, 하위 `participants/{uid}` | 약속과 참가자다. `roomId`가 없는 약속도 가능하다. |
| 약속 하위 `candidateSlots`, `votes`, `contentOptions`, `contentVotes`, `planItems`, `expenses` | 일정·활동 후보, 응답, 할 일, 지출이다. 투표 문서 ID는 참가자 UID와 후보 ID를 조합한다. |
| 약속 하위 `privateOrigins/{uid}`, `routes/{uid}`, `memories/{uid}`, `relationshipPairs/{pairId}` | 개인 출발지, 이동 경로, 참가자별 회고, 관계 집계의 중복 방지 기록이다. |
| `departureNotifications`, `meetupReminderPreferences`, `meetupReminders` | 약속·사용자별 알림 작업과 수신 설정이다. |

기존 규칙은 본인 프로필의 직접 읽기·생성·수정, 방 멤버의 방 조회, 약속 참가자의 약속 조회를 허용한다. `privateOrigins` 원문은 본인만 직접 읽을 수 있다. [인덱스 정의](../firebase/firestore.indexes.json)의 알림 조회와 참가자·방 멤버 조회 인덱스는 기존 서비스에서 사용한다.

## 구현과 검증

- 앱의 [일기 모델](../Aimasho/Core/Diary.swift), [사진 처리](../Aimasho/Media/PhotoFiles.swift), [인증](../Aimasho/Sharing/DiaryAuthentication.swift), [동기화](../Aimasho/Sharing/DiarySync.swift), [충돌 병합](../Aimasho/Sharing/SharedBook.swift)
- 서버의 [요청 검증](../functions/src/diary/domain.ts), [Firestore 트랜잭션](../functions/src/diary/service.ts), [기존 함수](../functions/src/index.ts), [관계 집계](../functions/src/relationships/service.ts)
- [두 계정 간 동기화 검사](../AimashoTests/SharedFlowTests.swift), [병합 검사](../AimashoTests/SharedBookTests.swift), [서버 단위 검사](../functions/src/diary/domain.test.ts), [에뮬레이터 통합 검사](../functions/tests/diary-http-e2e.mjs)
