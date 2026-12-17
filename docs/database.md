# aimasho 데이터베이스와 ERD

개인 일기는 앱 안에 저장한다. **공동 일기만** 생성하거나 참여한 계정끼리 사진과 장면을 동기화한다. 홈에서 촬영하거나 개인 일기에 친구 이름을 붙여도 사진을 전송하지 않는다.

이 문서는 저장소의 Swift 모델, Firebase 함수, 규칙을 기준으로 한다. 실행과 연결 설정은 [공동 일기 가이드](./shared-diaries.md)를 참고한다.

2026년 12월 17일에 Firebase 프로젝트 `aimasho`의 `sharedDiary` 함수와 Firestore 규칙을 확인했다. 임시 익명 계정 두 개로 일기 생성, 초대 발급, 미리보기, 참여, 한마디 좌표 저장과 다른 계정에서의 조회를 검증했다. 검사에 사용한 계정과 문서는 모두 삭제했다.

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
    Diary ||--o{ Invite : "초대장"
    Diary ||--o{ Photo : "사진 정보"
    Diary ||--o{ Scene : "시간대"
    Photo |o--|| Image : "파일 또는 삭제 기록"
    Scene ||--o{ Note : "한마디"
    Scene ||--o{ Sticker : "스티커"
    Diary {
        string id PK
        string owner FK
        string title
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
        string acceptedBy FK
    }
    Photo {
        string id PK
        string uid FK
        int minute
    }
    Image {
        string photoID PK
        bytes jpeg
        string deletedBy
    }
    Scene {
        int hour PK
        string title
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

한 일기에는 만든 사람을 포함한 참여자 1~8명이 있다. `Diary.owner`와 `Invite.issuer`는 만든 사람의 UID다. `Photo.uid`와 `Note.uid`는 각 항목의 작성자다. 참여자와 초대장의 관계는 이메일이나 별명에 의존하지 않는다. 한 계정이 여러 일기에 참여할 수 있다.

### Firestore 문서 경로

| 경로 | 문서 ID | 실제 저장값 |
| --- | --- | --- |
| `sharedDiaries/{id}` | 대문자 UUID | `id`, `owner`, `title`, `date`, `dayZone`, `revision`, `members[]`, `photos[]`, `scenes[]` |
| `sharedDiaries/{id}/images/{photoID}` | 사진 UUID | 유효한 사진은 `jpeg: Bytes`, 삭제 후에는 `deletedBy: String` 하나만 유지 |
| `sharedDiaryInvites/{tokenHash}` | 원본 토큰의 SHA-256 해시를 16진수로 표현한 값 | `id`는 일기 UUID, `issuer`는 발급자 UID, `expiresAt`은 Timestamp, `acceptedBy`는 사용 후 생기는 UID |
| `sharedDiaryQuotas/{uidHash}` | UID의 SHA-256 해시를 16진수로 표현한 값 | `minute`은 Unix 시간을 분으로 나눈 정수, 각 요청 이름은 해당 분의 호출 횟수 |

`photoID`, `tokenHash`, `uidHash`는 경로에서 얻는다. 일기 문서만 자신의 ID를 필드로도 보관한다. 사진 파일은 Firestore의 하위 문서에 저장하며 HTTP 전송 시 Base64로 인코딩한다. 사진 메타데이터를 조회해도 모든 JPEG가 함께 전송되지는 않는다.

| 필드 | 단위와 제약 |
| --- | --- |
| `date`, `dayZone` | Unix 초 정수와 시간대 식별자. 일기가 속한 달력 날짜를 유지한다. |
| `revision` | 생성 직후 1이다. 일기 문서를 갱신할 때 증가한다. 초대장만 발급할 때는 유지한다. |
| `members[].name` | 해당 일기에서 쓰는 별명. 앱 입력은 12자, 서버는 30자까지 허용한다. |
| `photos[].minute` | 촬영 기기의 자정부터 지난 분을 나타내는 0~1439 정수. 공동 일기 한 권에 200장까지 저장한다. |
| `scenes[].hour` | 0~23 정수. 제목, 한마디, 스티커가 모두 비면 해당 장면을 제거한다. 사진만 있는 시간도 표시한다. |
| `title`, `scenes[].title` | 서버 기준 각각 60자까지. 장면 제목은 비워 둘 수 있다. |
| `scenes[].notes[]` | 시간당 32개, 본문 56자까지. `page`는 0~49이며 생략하면 첫 페이지에 표시한다. `x`, `y`는 0~1 사이의 상대 좌표로 둘 다 저장하거나 둘 다 생략한다. |
| `scenes[].stickers[]` | 시간당 32개. `kind`는 허용된 8종 중 하나이고 `x`, `y`는 0~1 사이의 상대 좌표다. 같은 시간대의 모든 페이지에 적용한다. |

서버는 제목·별명·한마디의 입력을 각각 512바이트로 제한하고 앞뒤 공백을 제거한다. HTTP 요청 본문은 2,000,000바이트, 일기 데이터는 서버가 JSON으로 크기를 검사할 때 800,000바이트, JPEG는 한 장에 700,000바이트까지 허용한다. JPEG 한 변은 최대 4,096픽셀이다.

### 촬영 시각과 한마디 배치

선택한 일기 안에서 `hour = floor(minute / 60)`로 묶고 촬영 시각순으로 정렬한다. 같은 시간대 안에서 첫 사진을 0번으로 세어 `page = floor(index / 4)`를 계산한다. 사진에는 페이지 번호를 따로 저장하지 않는다.

| 같은 일기에 들어온 사진 | 표시 위치 |
| --- | --- |
| 12시 10분, 12시 20분, 12시 42분, 12시 45분 | 12시 첫 페이지 |
| 12시 59분 | 12시 두 번째 페이지 |
| 13시 1분 | 13시 첫 페이지 |

한마디는 장면의 페이지에 붙는다. 사진의 시각을 바꿔도 한마디는 원래 시간대에 남는다. 사진이 줄어 페이지가 사라지면 남은 마지막 페이지에서 한마디를 보여 준다. 위치 정보가 없는 이전 한마디는 기본 위치에 놓는다.

## 2. 인증과 접근 권한

개인 일기는 로그인 없이 사용할 수 있다. 공동 일기는 Firebase 익명 인증 또는 Apple 로그인으로 발급받은 ID 토큰을 HTTPS 요청에 첨부한다. 서버는 토큰의 유효성과 취소 여부를 확인한다.

### 계정 연결과 새 기기 복원

```mermaid
erDiagram
    FirebaseUser ||--o| AppleProvider : "연결"
    FirebaseUser ||--o| UserProfile : "본인만 접근"
    FirebaseUser ||--o{ Member : "참여"
    Diary ||--|{ Member : "권한 확인"
    FirebaseUser {
        string uid PK
    }
    AppleProvider {
        string providerUID PK
    }
    UserProfile {
        string uid PK
        array diaryBookIDs
    }
    Member {
        string uid FK
        string name
    }
    Diary {
        string id PK
    }
```

- **기존 기기에서 처음 연결**하면 동의를 받고 익명 계정의 ID 토큰과 Apple 인증 정보를 Firebase에 전달한다. 반환된 UID가 기존 공동 일기의 UID와 일치해야 키체인을 갱신한다. 이미 다른 계정과 연결된 경우 자동으로 계정을 바꾸지 않는다.
- **새 기기에서 로그인**하면 본인의 `users/{uid}.diaryBookIDs`에 있는 공동 일기 UUID를 조회한다. 기기에 이미 있던 공동 일기도 같은 UID인지 확인하고 Firestore 배열에 중복 없이 추가한다. 기존 프로필 필드, 사진, 일기 내용은 이 작업에서 변경하지 않는다. 앱은 목록을 한 계정당 1,024개까지 처리한다.
- **복구할 때** 일기마다 `sharedDiary.read`의 참여 권한과 응답의 UID를 확인한다. 목록에 ID가 있어도 참여자가 아니면 가져올 수 없다. 한 번에 10권씩 확인하고, 남은 일기는 설정에서 다시 불러온다. 저장되지 않은 개인 일기나 Apple에 연결하지 않은 익명 계정은 이 방법으로 복구할 수 없다.
- **접근 철회와 로그아웃**을 구분한다. Apple이 권한 철회를 확인하면 갱신 토큰을 무효화하고 공동 일기를 숨긴다. 다시 인증할 때 원래 UID를 확인한다. 사용자가 직접 로그아웃하면 미전송 편집이 없는지, 원격 목록에 공동 일기가 등록됐는지 확인하고 기기의 공동 일기 사본을 제거한다. 개인 일기와 기기별 장식 설정은 남긴다.

[Apple 인증 요청](../Aimasho/Sharing/AppleLogin.swift) · [계정 전환](../Aimasho/Sharing/DiaryAccount.swift) · [복구 목록](../Aimasho/Sharing/DiaryDirectory.swift) · [설정 및 배포](./testflight.md)

[Firestore 규칙](../firebase/firestore.rules)은 공동 일기 경로에 클라이언트의 직접 읽기·쓰기를 허용하지 않는다. 앱은 `asia-northeast1` 리전의 HTTPS 함수 `sharedDiary`를 호출한다. 함수가 요청자와 해당 일기의 관계를 확인하고 Admin SDK로 읽고 쓴다.

| 요청 | 허용 대상 | 데이터 변경 |
| --- | --- | --- |
| `create` | 인증된 사용자 | 만든 사람을 첫 참여자로 등록한다. |
| `invite` | 일기를 만든 사람 | 초대 문서를 발급한다. |
| `preview` | 유효한 초대 링크를 연 인증 사용자 | 일기 ID, 제목, 인원수, 본인 참여 여부, 사용 여부, 만료 시각만 돌려준다. 참여자는 바뀌지 않는다. |
| `join` | 유효한 링크를 사용한 계정 | 한 트랜잭션에서 초대 사용자를 기록하고 참여자를 추가한다. |
| `read`, `image` | 해당 일기 참여자 | 전체 일기 정보 또는 요청한 JPEG 한 장을 조회한다. |
| `add` | 해당 일기 참여자 | 서버가 인증 UID를 사진 작성자로 지정한다. |
| `retime`, `remove` | 사진 작성자 | 시각을 변경하거나 사진을 삭제한다. |
| `edit` | 해당 일기 참여자 | 제목과 스티커를 함께 편집한다. 자신이 쓴 한마디만 수정·이동·삭제할 수 있다. |

호출 한도는 UID별로 매분 새로 계산한다. `create` 12회, `invite` 20회, `join` 30회, `preview`·`add` 각각 60회, `read`·`retime`·`edit` 각각 120회, `image`·`remove` 각각 240회다. 문서 접근 권한을 검사하기 전에 요청 횟수를 집계하므로 거절된 요청도 포함될 수 있다.

### 초대장의 수명

1. 만든 사람이 초대 화면을 열면 앱이 링크를 준비한다. 서버는 32바이트 난수로 43자 토큰을 만들고 해시로 문서를 찾는다. QR과 링크는 같은 토큰을 쓴다. 앱은 실행 중에만 원본 토큰을 보관하며 화면을 다시 열 때 기존 링크가 유효한지 확인한다.
2. `preview`가 돌려주는 `joined`는 요청자의 기존 참여 여부, `redeemed`는 링크의 사용 여부다. `memberCount`는 만든 사람을 포함한 인원수이고 `expiresAt`은 Unix 초다. 이 단계에서는 사진, 한마디, 참여자 이름을 보내지 않는다.
3. 참여 중인 사용자는 유효한 링크를 열면 바로 일기로 이동한다. 새 사용자가 참여하면 `acceptedBy`에 UID를 기록한다. 두 계정이 동시에 참여를 시도해도 한 계정만 성공한다. 사용된 링크는 발급자와 해당 사용자만 미리 볼 수 있다.
4. 링크는 발급 후 24시간이 지나면 만료된다. 만료된 링크의 미리보기와 참여 요청은 HTTP 410을 반환한다. 이미 참여한 사람의 일기 열람 권한은 유지된다. 만료 문서의 물리적 삭제는 별도 TTL 설정이 필요하다.

초대할 친구를 앱에서 미리 선택해도 링크는 특정 UID에 묶이지 않는다. 링크를 먼저 사용한 사람이 이전 사진도 열람할 수 있으므로 친구마다 다른 링크를 보낸다. 현재 API에 참여자 강퇴, 참여 철회, 공동 일기 전체 삭제는 없다.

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
| UserDefaults | `diary.person.{번호}`, `diary.additionalPeople`, `diary.pinnedCompanions`, `diary.sharing.nickname`, `diary.language` 등 기기 설정을 보관한다. |
| Keychain | 앱과 서버 주소별로 Firebase 갱신 토큰을 보관한다. Apple 계정은 Firebase UID 및 Apple 사용자 식별자를 함께 기록한다. Apple ID 토큰과 nonce는 저장하지 않는다. 잠금 해제 시 해당 기기에서만 사용한다. |

### 기기와 서버의 차이

- `DiaryBook.date`는 Swift `Date`의 기본 JSON 인코딩을 쓴다. 기준일은 2001년 1월 1일 UTC다. 서버의 `date`는 1970년 기준 Unix 초이므로 숫자를 그대로 복사하면 날짜가 달라진다.
- 기기는 `scenes`를 시간별 사전으로, 서버는 `hour`가 있는 배열로 표현한다. `DiaryBook.sharing`이 없는 개인 일기와 예시 일기는 동기화 대상에서 제외한다.
- `SharedBinding.userID`는 이 사본의 사용자 UID이고 `people`은 UID를 기기 내 정수로 변환한다. 본인은 0이다. 같은 UID로 다시 만난 친구는 기존 번호를 사용한다. 기기의 표시용 별명, `paperID`, `isPick`은 서버에 보내지 않는다.
- 친구별 사진첩은 기기에서 일기를 필터링한다. 한 명을 고르면 그 사람이 포함된 모든 일기를, 여러 명을 고르면 본인을 제외한 멤버 구성이 정확히 일치하는 일기를 모은다. 동일한 사진을 복사하지 않는다.

### 동시 편집과 연결 끊김

1. 앱이 우선 기기에 저장한다. `sharing.base`와 현재 일기를 비교하여 미전송 변경을 하나씩 보낸다. 생성, 초대, 첫 참여에는 서버 연결이 필요하다.
2. 장면 편집 시 서버가 `revision` 불일치를 발견하면 HTTP 409를 반환한다. 앱은 최신 상태를 다시 받아 서로 다른 ID로 추가한 항목을 합친다. 기존 항목을 한쪽에서 지운 경우 삭제를 우선한다.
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
