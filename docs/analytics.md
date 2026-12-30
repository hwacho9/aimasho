# DiaryRoll 사용 분석

iPhone과 iPad에서 저장된 선택이 없으면 Apple 로그인·가입, 첫 공유나 초대 미리보기 전의 동의 화면에 **앱 사용 분석**을 선택 항목으로 표시한다. 개인 일기만 쓸 때는 먼저 묻지 않는다. 분석을 선택하고 **동의하고 계속하기**를 누르거나 설정에서 허용하면 Google Analytics for Firebase가 시작되고 이후 실행부터 자동으로 수집한다. 허용 전에 한 행동은 저장해 두거나 소급 전송하지 않는다. 선택하지 않고 진행해도 일기 저장·공유, 로그인, 알림을 그대로 쓸 수 있다.

**설정 → 개인정보** 또는 **설정 → 동의 내역 → 앱 사용 분석**을 열면 현재 상태를 확인하고 분석을 중단하거나 다시 허용할 수 있다. 중단하면 추가 수집을 멈추고 기기에 남은 분석 데이터를 초기화한다. 이미 서버로 전송한 기록은 이 동작으로 삭제되지 않는다. [Apple 심사 지침 5.1.1(ii)](https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage)을 참고한다.

빌드 11의 설정에서 직접 저장한 허용과 거절은 업데이트 후에도 유지한다. 이전에 토글을 한 번도 건드리지 않은 기기는 저장된 값이 없어 첫 실행 때 선택한다.

## 어디서 확인하나요?

[Firebase Analytics](https://console.firebase.google.com/project/aimasho/analytics)에서 `app.aimasho.diary` iOS 스트림을 선택한다. 프로젝트에 앱이 여러 개 있으므로 DiaryRoll의 스트림 ID `16564433225`로 구분한다. 아래 이벤트는 참여에 동의한 기기에서만 발생한다. 이벤트 수는 행동 횟수이므로 사용자 수와 다를 수 있다.

[화면·이벤트 사전](./analytics-events.md)에서 **화면 30개, 행동·상태 311개, 주요 결과 7개**를 한국어로 찾아볼 수 있다. 화면은 `screen_view`의 값으로 구분한다. 빌드 13에서는 친구 선택 화면과 행동 7개를 추가해 행동 300개를 기록했다. 이후 일기 상단에서 다이어리 설정으로 바로 이동하도록 바꾸면서 메뉴와 앱 설정 진입 이벤트 2개를 제외하고, 기존 일기에서 초대를 시작하는 과정에 이벤트 3개를 추가했다. 알림함에서 화면 1개와 행동 10개를 추가했다. 버전별로 비교할 때는 각 빌드의 배포 시점을 기준으로 기간을 나눈다.

| 궁금한 점 | 확인 방법 |
| --- | --- |
| 자주 보는 화면과 머무는 시간 | GA4의 [페이지 및 화면 보고서](https://support.google.com/analytics/answer/12926732?hl=ko)에서 화면 이름이나 화면 클래스로 비교한다. |
| 홈을 보고 어디로 가는지 | [경로 탐색 분석](https://support.google.com/analytics/answer/9317498?hl=ko)에서 시작점을 화면 이름 `home`으로 지정하고 다음 단계의 화면 또는 이벤트 이름을 확인한다. |
| 사진을 추가하기 전에 어디서 나가는지 | [유입경로 탐색 분석](https://support.google.com/analytics/answer/9327974?hl=ko)에서 아래 예시의 이벤트를 단계로 지정한다. 중간에 화면 조회나 편집이 들어갈 수 있으므로 단계 사이에 다른 이벤트를 허용한다. |
| 같은 버튼을 어느 화면에서 더 자주 누르는지 | 이벤트 이름으로 필터링하고 `app_screen`별로 나눈다. 분석에 쓸 맞춤 매개변수는 해당 속성에서 [이벤트 범위 맞춤 측정기준](https://support.google.com/analytics/answer/14239696?hl=ko)으로 등록했는지 확인한다. |

### 유입경로 예시

- **홈에서 개인 일기 만들기** · `ui_home_new_diary` → `ui_album_title_input` → `ui_new_diary_create` → `diary_created` → `ui_photo_import_submit` → `diary_photo_added`. 첫 일기 버튼이나 달력에서 시작한 경우는 출발 이벤트가 다르다.
- **사진 상세에서 삭제** · `ui_diary_photo_open` → `ui_photo_detail_delete_tap` → `ui_photo_delete_confirm` → `ui_photo_deleted`. `ui_photo_delete_cancel`과 `ui_photo_delete_failed`를 구분한다.
- **친구별 사진첩에서 바로 초대** · `ui_home_group_open` → `ui_library_invite_group` → `diary_created` → `diary_invite_created`. 이 경로는 사진첩의 친구를 자동으로 초대하므로 친구 선택 화면을 거치지 않는다.
- **친구 목록에서 골라 새 일기 만들기** · `ui_invite_pick_open` → `ui_invite_pick_add` → `ui_invite_pick_apply` → `ui_sharing_create_with_friends` → `diary_invite_created`. 선택 완료 후 실제로 일기를 만든 경우에만 초대가 발송된다.
- **기존 일기에 추가 초대** · `ui_invite_pick_open` → `ui_invite_pick_add` → `ui_invite_pick_send` → `diary_invite_created`. 선택 화면은 `app_screen = friend_picker`로 찾는다. 초대 화면을 열 때 새 링크도 발급할 수 있으므로 추가 초대의 결과를 볼 때는 보내기 요청 이후의 이벤트를 확인한다.
- **초대받은 기기에서 참여** · `ui_invite_link_open` → `screen_view` 중 `app_screen = invite_preview` → `ui_sharing_join` → `diary_joined`. 초대장이 도착했을 때 아직 분석 동의가 없으면 첫 단계는 남지 않는다. 링크를 보낸 기기와 받은 기기의 행동을 토큰으로 연결하지 않는다.

### 화면과 행동을 연결하는 값

| 값 | 의미 |
| --- | --- |
| `screen_name`, `screen_class` | [수동 화면 조회](https://firebase.google.com/docs/analytics/screenviews)에 쓰는 동일한 고정 이름이다. 기기 언어나 앨범 제목에 따라 달라지지 않는다. |
| `app_screen` | 이벤트가 발생할 때 보이는 화면이다. 앱 실행 직후 화면을 표시하기 전에 도착한 링크 등에는 생략될 수 있다. |
| `previous_screen` | 직전에 기록한 화면으로 `screen_view`에만 붙는다. 분석 시작, 재허용, 백그라운드 복귀 후 첫 화면은 이전 화면을 비운다. |
| `ui_…` | 버튼, 화면 안의 전환, 편집 동작, 취소, 제한, 오류 등의 이벤트 이름이다. 입력은 해당 편집 화면에서 처음 직접 바꿨을 때만 기록한다. 공유 버튼은 누른 시점까지만 확인한다. |

화면을 다시 그리거나 동일한 화면이 중복 표시되면 조회를 한 번만 기록한다. 사진 자르기처럼 덮인 화면을 닫아서 기존 화면으로 돌아가면 다시 조회한 것으로 본다. 시스템 사진 선택기, Apple 로그인 창, 공유 대상 등 시스템 내부 동작은 수집하지 않는다. 원시 터치 좌표, 모든 스크롤, 키 입력이나 화면 녹화도 수집하지 않는다.

## 주요 결과 이벤트

| 이벤트 | 집계 기준 | 추가 항목 |
| --- | --- | --- |
| `diary_created` | 사용자가 새 일기를 직접 만들어 저장했을 때 | `diary_type`, `has_place` |
| `diary_invite_created` | 새 링크를 발급하거나 새 일기 또는 기존 일기에 친구를 직접 초대했을 때. 여러 명을 함께 초대해도 요청당 1회이며 기존 링크 재사용은 제외 | 없음 |
| `diary_joined` | 초대를 수락하고 공동 일기를 처음 추가했을 때 | 없음 |
| `diary_photo_added` | 촬영 또는 가져오기를 확정해 저장했을 때. 여러 장을 한 번에 추가하면 1회 | `diary_type` |
| `diary_note_added` | 새 한마디를 저장했을 때. 수정과 이동은 제외 | `diary_type` |
| `diary_sticker_added` | 새 스티커를 붙였을 때. 이동은 제외 | `diary_type` |
| `diary_place_changed` | 기존 앨범의 장소를 추가·수정·삭제했을 때 | `diary_type`, `has_place` |

`diary_type`은 `personal` 또는 `shared`다. `has_place`는 저장 직후 장소 이름이 있는지 `yes` 또는 `no`로만 표시한다. 홈에서 사진을 추가하면서 자동으로 오늘 일기가 만들어지면 사진 추가만 집계한다. 공유 초대를 실제로 받은 사람 수나 링크 전달 횟수는 추적하지 않는다. 일반 보고서에서 두 매개변수로 분석하려면 해당 GA4 속성의 이벤트 범위 맞춤 측정기준 등록 여부를 확인한다.

## 데이터 범위

- 앱이 직접 보내는 값은 [고정 화면·행동 이름](../Aimasho/App/DiaryTelemetry.swift)과 [이벤트별 분류](../Aimasho/App/DiaryAnalytics.swift)로 제한한다. 일기·계정 ID, 제목과 글, 사진, 장소 이름과 좌표, 검색어, 초대 토큰, 친구 이름, 푸시 토큰은 전달하지 않는다.
- 동의 후에는 SDK가 [앱 인스턴스 ID, 세션 등 앱 사용 정보와 IP 기반 대략적인 지역](https://support.google.com/analytics/answer/10285841)을 처리할 수 있다. 분석 목적으로 위치 권한을 요청하지 않는다.
- [FirebaseAnalyticsCore](https://firebase.google.com/docs/analytics/ios/configure-data-collection)를 사용하고 IDFV 수집과 자동 화면 보고를 끈다. 광고 저장·광고 사용자 데이터·맞춤 광고 동의는 모두 거부 상태로 유지한다. 앱의 로그인 ID는 Analytics에 설정하지 않는다.

## 개발과 검증

Xcode의 iOS 타깃은 기존 `Config/Local.xcconfig`의 `AIMASHO_FIREBASE_API_KEY`와 등록된 DiaryRoll 앱 ID를 사용한다. 키가 없거나 번들 ID가 다르면 분석을 시작하지 않고 동의창도 표시하지 않는다. macOS 앱에서는 SDK를 연결하지 않는다. Firebase 함수나 Firestore에 분석용 데이터를 쓰지 않는다.

단위 테스트는 별도 설정 저장소와 테스트용 수신기로 동의 전후, 겹친 화면, 복귀, 화면 안의 모드 전환과 이벤트 형식을 검사한다. UI 테스트는 실제 SDK를 호출하지 않는다. Debug 빌드에서 `-uiTestDiary`와 `-uiTestAnalytics`를 함께 지정하면 테스트용 수신기가 기기 로그에 `DiaryRollUITest`와 고정 이벤트·화면 이름만 출력한다. 네트워크 전송은 별도로 [Firebase DebugView](https://firebase.google.com/docs/analytics/debugview)에서 검증한다.

### 빌드 12의 Firebase 수신 검증

2026년 12월 27일 00시 43분부터 00시 49분 사이(일본 시간)에 iOS 26.5 전용 시뮬레이터에서 같은 소스의 Release 빌드 1.0.0 (12)를 설치했다. 테스트용 수신기를 쓰지 않고 `-FIRDebugEnabled`로 실행한 뒤, 앱에서 분석을 허용했다. [Firebase DebugView](https://firebase.google.com/docs/analytics/debugview)에서 다음 기록을 확인했다.

| 확인한 동작 | 서버에 표시된 결과 |
| --- | --- |
| 게스트 시작과 새 일기 열기 | `ui_welcome_guest`와 `ui_home_new_diary` 각 1건 |
| 제목을 입력하고 개인 일기 저장 | `ui_album_title_input`, `ui_new_diary_create`, `diary_created` 각 1건. 저장 결과의 `app_screen`은 `new_diary`, `diary_type`은 `personal`, `has_place`는 `no`였다. 제목 원문은 매개변수에 없었다. |
| 사진 추가 취소 | `ui_photo_import_cancel` 1건. 복귀 시 `previous_screen`은 `photo_import`, `app_screen`은 `diary`였다. |
| 설정에서 분석을 중단하고 사진첩과 새 일기 열기 | 중단 직전까지의 이벤트가 도착한 뒤 총 27건(화면 조회 8건 포함), 오류 0건을 유지했다. 중단 이후 화면과 행동은 추가되지 않았으며 기기의 저장된 허용 값도 `false`였다. |

이 검증은 실제 SDK에서 Google 서버까지의 대표 경로를 확인했다. TestFlight로 설치한 실기기에서의 수신, 일반 GA4 보고서 반영 및 모든 이벤트의 개별 수신은 검증 범위에 포함되지 않는다. 테스트용 시뮬레이터는 검증 후 삭제했다.

### 시뮬레이터에서 확인한 순서

아래는 `testAnalyticsDiaryFlowWithNestedCropAndReturn`에서 게스트로 일기를 만들고, 사진 자르기를 취소한 뒤 원본을 추가한 테스트 기록이다. 같은 화면에서 연속으로 발생한 이벤트를 한 줄로 묶었다. 운영 사용자의 기록은 포함하지 않았다.

| 순서 | `screen_view`의 화면 이름 | 다음 화면으로 이동하기 전에 기록한 이벤트 |
| --- | --- | --- |
| 1 | `welcome` | `ui_welcome_guest` |
| 2 | `home` | `ui_home_new_diary` |
| 3 | `new_diary` | `ui_album_title_input` → `ui_new_diary_create` → `diary_created` |
| 4 | `diary` | 생성한 일기가 열리고 사진 추가 화면이 자동으로 표시됨 |
| 5 | `photo_import` | 테스트용 사진을 선택하고 자르기 화면으로 이동 |
| 6 | `photo_crop` | `ui_photo_crop_cancel` |
| 7 | `photo_import` | `ui_photo_import_submit` → `diary_photo_added` |
| 8 | `diary` | `ui_diary_home` |
| 9 | `home` | `ui_home_settings` |
| 10 | `settings` | `ui_settings_done` |
| 11 | `home` | 홈으로 돌아옴 |
