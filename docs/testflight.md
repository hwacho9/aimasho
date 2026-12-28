# DiaryRoll iOS TestFlight 배포

앱 번들 ID는 `app.aimasho.diary`이고 Xcode 프로젝트와 iOS 스킴은 모두 `Aimasho`다. [배포 스크립트](../scripts/testflight.sh)의 `upload`는 **내부 테스트 전용**이다. 외부 테스터에게 제공할 때는 `upload-external`로 새 빌드를 올린다. 두 명령 모두 앱 출시나 심사 제출을 자동으로 진행하지 않는다. 자동 배포가 켜진 내부 그룹에는 Apple의 빌드 처리 후 배포될 수 있으므로 업로드 전에 그룹 설정을 확인한다.

## 등록된 앱

2026년 12월 17일에 [App Store Connect의 aimasho](https://appstoreconnect.apple.com/apps/6848431080/distribution/info)를 iOS 앱으로 등록했다. 기본 언어는 일본어이며 사용자 접근은 제한되어 있다. 번들 ID와 SKU는 모두 `app.aimasho.diary`다. Apple Developer에서 **Aimasho Diary**를 Sign in with Apple의 기본 App ID로 설정했다. 이전 프로젝트의 `app.aimasho.aimasho`는 그대로 두었다.

## 빌드 전 확인

1. **Apple Developer**의 [Identifiers](https://developer.apple.com/account/resources/identifiers/list)에서 유료 Apple Developer Program 팀의 명시적 App ID `app.aimasho.diary`를 확인한다. [Sign in with Apple](https://developer.apple.com/help/account/capabilities/about-sign-in-with-apple)을 활성화한다. 처음 등록하는 독립 앱이면 기본 App ID로 설정한다.
2. [Firebase 인증 설정](https://console.firebase.google.com/project/aimasho/authentication/providers)에서 익명 인증을 유지하고 Apple 제공자를 켠다. iOS 앱 등록의 번들 ID도 확인한다. [Firebase의 Apple 설정](https://firebase.google.com/docs/auth/ios/apple)에 따라 OAuth 코드 교환과 토큰 철회를 설정할 때는 Services ID, Team ID, Apple 로그인용 Key ID와 전용 개인 키를 Firebase에 등록한다. 이 프로젝트의 반환 URL은 `https://aimasho.firebaseapp.com/__/auth/handler`다.
3. [App Store Connect 앱 정보](https://appstoreconnect.apple.com/apps/6848431080/distribution/info)에서 Apple ID `6848431080`과 번들 ID를 확인한다. 앱이 보이지 않으면 로그인한 팀과 앱 접근 권한을 확인한다.
4. Mac에 [Xcode 26 이상과 iOS 26 이상 SDK](https://developer.apple.com/support/upcoming-requirements/?id=02032026a)를 설치하고 Xcode 설정의 Apple Accounts에 해당 팀 계정을 추가한다. `xcodebuild -version`과 `xcrun --sdk iphoneos --show-sdk-version`으로 현재 경로의 도구를 확인한다. Xcode를 여러 개 설치했다면 `DEVELOPER_DIR`로 선택할 수 있다.
5. 저장소 루트에서 Git 추적 대상에서 제외된 `Config/Local.xcconfig`에 [공동 일기 가이드](./shared-diaries.md)의 iOS 클라이언트 API 키와 서명 팀 ID를 넣는다. 키 값은 Firebase 프로젝트 설정의 **해당 iOS 앱**에서 받는다. 이 스크립트는 Release 설정과 빌드된 앱에서 같은 키를 확인한다.
6. [초대 사이트 설정](./shared-diaries.md#초대-전용-사이트-관리)에서 설치 그룹 코드와 허용 해시가 일치하는지 확인한다. 가입 한도를 바꾸거나 새 링크를 발급할 때는 기존 초대장을 받은 사람에게도 미치는 영향을 고려한다.

```xcconfig
AIMASHO_FIREBASE_API_KEY = <Firebase iOS API 키>
DEVELOPMENT_TEAM = <Apple 개발 팀 ID>
```

Xcode 계정 대신 [App Store Connect 팀 API 키](https://developer.apple.com/videos/play/wwdc2021/10204/)를 사용할 수도 있다. 이 경우 환경 변수 `ASC_KEY_PATH`에 저장소 밖의 .p8 파일 절대 경로, `ASC_KEY_ID`와 `ASC_ISSUER_ID`에 해당 키의 ID와 발급자 ID를 지정한다. 세 변수를 모두 비우면 Xcode 계정을 사용한다. 서명과 업로드에 필요한 팀 권한이 있어야 한다. Apple 로그인용 키와 App Store Connect 업로드용 키는 용도가 다르다. 두 개인 키 모두 앱, Git, 채팅에 넣지 않는다.

## TestFlight 빌드 올리기

첫 정식 출시 버전은 **1.0.0**이다. 2026년 12월 18일 App Store Connect의 iOS 출시 초안과 Xcode 프로젝트의 공통 `MARKETING_VERSION`을 `1.0.0`으로 맞췄다. 첫 출시 전에는 `CURRENT_PROJECT_VERSION`에 해당하는 빌드 번호만 올린다. [Apple의 빌드 관리 안내](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)에 따라 정식 출시에는 버전이 일치하는 빌드를 선택한다.

[TestFlight 외부 심사](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/)에서는 같은 버전의 빌드를 한 번에 하나만 심사할 수 있다. 기존 심사가 진행 중일 때도 다음 빌드를 업로드할 수 있다. 기존 심사가 끝나거나 해당 심사 요청을 취소한 뒤 새 빌드를 제출한다.

### 이전 업로드

2026년 12월 17일에 첫 실행 로그인·가입 화면을 포함한 `1.0.0 (2)`를 TestFlight 내부 테스트용으로 업로드했다. 같은 코드로 `1.0.0 (3)`을 업로드해 `aimasho External` 그룹의 TestFlight 베타 심사에 제출했다. 공개 링크의 참여 상한은 30명으로 설정했다. 빌드 3의 심사를 유지하면서 초대를 받은 친구가 직접 이름을 정하고 참여하는 `1.0.1 (4)`를 같은 그룹의 외부 베타 심사에 제출했다. 제출 직후 두 빌드 모두 심사 대기 상태였다.

`1.0.2 (5)`는 가상 친구를 제거하고 HTTPS 초대 링크와 TestFlight 설치 안내를 추가한 외부 테스트용 빌드다. 기존 심사를 유지하기 위해 버전을 올려 업로드했다.

2026년 12월 18일 `1.0.0 (6)`을 업로드했다. 빌드 5와 앱 기능은 같고 버전과 빌드 번호만 바꿨다. 빌드 3과 4의 심사 요청을 철회했고 빌드 5는 외부 심사를 요청하지 않았다. `aimasho External` 그룹에서 `1.0.0 (6)`만 외부 베타 심사에 제출했다. 제출 직후 빌드 6은 심사 대기, 빌드 3과 4는 제출 준비 완료 상태였다. App Store 정식 출시는 제출하지 않았다.

2026년 12월 18일 Apple 로그인 후 이름 설정과 사진 삭제를 개선한 `1.0.0 (7)`을 업로드했다. `aimasho Internal`에서 빌드 2와 3을 제외하고 기존 테스터 2명에게 빌드 7을 수동 배포했다. 내부 그룹에는 빌드 6과 7이 있다. `aimasho External`에서는 빌드 6의 심사 요청을 철회하고 빌드 7을 제출했다. 제출 직후 빌드 7만 심사 대기 상태였고 공개 링크의 참여 상한은 30명이다. 승인된 빌드가 있어야 링크로 참여할 수 있다.

2026년 12월 18일 `1.0.0 (8)`을 업로드했다. 일기 화면 하단에 페이지 삭제 버튼을 고정하고 사진을 길게 눌러 자리를 바꿀 수 있도록 했다. 개인 프로필 아이콘, 친구 목록, 앨범 이름과 날짜 편집, 앨범 삭제 기능을 추가했다. 공동 일기 동기화를 위해 운영 Firebase의 `sharedDiary` 함수만 업데이트했다.

빌드 8의 수출 규정 답변과 일본어 테스트 안내를 저장하고 `aimasho Internal`의 기존 테스터 2명에게 수동 배포했다. `aimasho External`에 추가해 베타 심사를 요청한 뒤 그룹의 빌드 목록에서 빌드 8이 **테스트 중**으로 표시되는 것을 확인했다. 이미 외부 테스트 중이던 빌드 7과 공개 링크의 참여 상한 30명은 유지했다. App Store 정식 출시는 제출하지 않았다.

2026년 12월 19일 01시 37분(일본 시간)에 `1.0.0 (9)`를 TestFlight에 업로드했다. 같은 링크로 여러 명이 참여할 수 있고 친구별 사진첩에서 새 공동 일기를 만들면 그 친구들에게 초대가 간다. 프로필과 일기 사진 자르기, 손가락을 따라가는 페이지 이동, 한마디와 스티커 알림 권한을 추가했다. `sharedDiary` 함수와 `aimasho-invite` 전용 사이트를 업데이트했다. 푸시 전송은 [알림 설정](./shared-diaries.md#iphone-알림)과 `sendDiaryActivity` 함수 배포가 필요하다.

빌드 9의 수출 규정 답변과 일본어 테스트 안내를 저장하고 기존 내부 그룹에 추가했다. 외부 그룹에도 추가해 베타 심사를 요청했다. 두 그룹의 빌드 탭에서 모두 `1.0.0 (9)`가 **테스트 중**인 것을 확인했다. 내부 테스터 2명, 외부 테스터 2명이며 공개 링크의 상한은 30명이다. 정식 출시 심사는 요청하지 않았다.

같은 날 `app.aimasho.diary`에만 사용할 수 있는 운영 APNs 키를 발급해 Secret Manager에 저장했다. `sendDiaryActivity` 배포 후 함수가 `ACTIVE` 상태이고 `sharedDiaryActivity` 문서 생성 이벤트와 운영 키가 연결된 것을 확인했다. 에뮬레이터와 모의 전송으로 수신자 필터링, 전송 중복 방지, 만료된 기기 등록 해제를 검증했다. 실기기 간 알림 수신은 아직 확인하지 않았다.

2026년 12월 20일 19시 52분(일본 시간)에 `1.0.0 (10)`을 내부·외부 테스트가 가능한 빌드로 업로드했고 Apple이 처리를 시작했다. 앱 표시 이름은 DiaryRoll이고 아이콘은 청록색 렌즈 D다. 번들 ID, Apple 로그인, 푸시 알림, 공동 일기 링크 설정은 유지했다. 초대 전용 사이트 `aimasho-invite`에 새 이름과 아이콘을 배포하고 기존 TestFlight 그룹 코드와 앱 연결 파일이 일치하는지 확인했다.

2026년 12월 20일에 App Store Connect의 일본어·한국어 이름을 모두 **DiaryRoll**로 저장했다. 기본 언어는 일본어다. 1.0.0 초안에 언어별로 iPhone 중형, iPhone 대형, iPad 13형 스크린샷을 각 6장씩 등록했다. 정식 출시 심사는 제출하지 않았다.

빌드 10의 수출 규정 답변을 저장하고 일본어 테스트 안내와 함께 기존 두 그룹에 배포했다. [내부 그룹](https://appstoreconnect.apple.com/teams/5018427e-1e8b-4920-b70b-6cde5f5b3c86/apps/6848431080/testflight/groups/ee349b7c-4a91-43cb-a83e-e5058e8521a8/builds)과 [외부 그룹](https://appstoreconnect.apple.com/teams/5018427e-1e8b-4920-b70b-6cde5f5b3c86/apps/6848431080/testflight/groups/3a2e7305-c515-4f70-a9dd-1e1bd0333578/builds)의 빌드 목록에서 `1.0.0 (10)`이 모두 **테스트 중**으로 표시됐다. 내부 2명, 외부 2명이며 공개 링크의 상한은 30명이다. 업로드한 아카이브에서 iPhone과 iPad 모두 DiaryRoll 아이콘을 사용하는 것을 확인했다. 앱 아이콘 원본은 [시안 C](../Aimasho/AppIcon.xcassets/DiaryRoll.appiconset/DiaryRoll.png)와 같다.

### 빌드 11

2026년 12월 26일 `1.0.0 (11)`을 업로드했다. 일기 장소 추가·검색·수정·삭제, 영어 화면과 알림, 설정 간소화, 선택적 [Firebase Analytics](./analytics.md)를 포함한다. 공동 일기와 알림 함수, 초대 전용 사이트의 배포도 확인했다.

[빌드 11 상세](https://appstoreconnect.apple.com/teams/5018427e-1e8b-4920-b70b-6cde5f5b3c86/apps/6848431080/testflight/ios/75019cea-0d2d-49ca-afc6-ad31541287e6)에서 수출 규정 답변과 일본어 테스트 안내를 저장했다. 내부 그룹에 배포하고 외부 베타 심사를 제출한 뒤 두 그룹에서 모두 **테스트 중**으로 표시되는 것을 확인했다. 배포 당시 내부 2명, 외부 2명이며 기존 공개 링크의 상한은 30명이다. App Store 정식 출시 심사는 제출하지 않았다.

업로드 경고 두 종류가 있었다. DiaryRoll 본체와 dSYM의 UUID는 일치했다. FirebaseAnalytics와 GoogleAppMeasurement 프레임워크의 dSYM은 SDK에 없어 해당 라이브러리 내부의 충돌 분석이 제한될 수 있다. Apple은 2027년 4월부터 업로드 시 iOS 27 이상 SDK가 필요하다고 안내했다. 빌드 11은 iOS 26.5 SDK로 업로드에 성공했다.

### 빌드 12

2026년 12월 27일 [DiaryRoll 1.0.0 (12)](https://appstoreconnect.apple.com/teams/5018427e-1e8b-4920-b70b-6cde5f5b3c86/apps/6848431080/testflight/ios/b747c865-3ebf-4694-9380-a611dfdc1ee9)를 업로드했다. 수출 규정 답변과 일본어 테스트 안내를 저장하고, 기존 두 그룹에 추가해 외부 베타 심사를 제출했다. [내부 그룹](https://appstoreconnect.apple.com/teams/5018427e-1e8b-4920-b70b-6cde5f5b3c86/apps/6848431080/testflight/groups/ee349b7c-4a91-43cb-a83e-e5058e8521a8/builds)과 [외부 그룹](https://appstoreconnect.apple.com/teams/5018427e-1e8b-4920-b70b-6cde5f5b3c86/apps/6848431080/testflight/groups/3a2e7305-c515-4f70-a9dd-1e1bd0333578/builds) 모두 빌드 12의 **테스트 중** 표시를 확인했다. 배포 시점에 내부 2명, 외부 2명이며 외부 공개 링크는 기존 한도 30명을 유지했다. 정식 출시 심사는 제출하지 않았다.

첫 실행 시 사용 분석 선택, 설정의 개인정보 메뉴와 [화면·행동 분석](./analytics.md#빌드-12의-firebase-수신-검증)을 포함한다. 앱 본체와 dSYM의 UUID는 일치했다. 빌드 11과 마찬가지로 FirebaseAnalytics와 GoogleAppMeasurement의 dSYM 누락과 2027년 4월 이후 iOS 27 SDK 요건에 관한 업로드 경고가 있었다.

### 빌드 13

2026년 12월 27일 01시 21분(일본 시간)에 [DiaryRoll 1.0.0 (13)](https://appstoreconnect.apple.com/teams/5018427e-1e8b-4920-b70b-6cde5f5b3c86/apps/6848431080/testflight/ios/3260e305-ecba-4d15-807f-be0afadf9f44) 업로드가 완료됐다. 수출 규정 답변과 일본어 테스트 안내를 저장하고 외부 베타 심사에 제출했다. 01시 28분에 [내부 그룹](https://appstoreconnect.apple.com/teams/5018427e-1e8b-4920-b70b-6cde5f5b3c86/apps/6848431080/testflight/groups/ee349b7c-4a91-43cb-a83e-e5058e8521a8/builds)과 [외부 그룹](https://appstoreconnect.apple.com/teams/5018427e-1e8b-4920-b70b-6cde5f5b3c86/apps/6848431080/testflight/groups/3a2e7305-c515-4f70-a9dd-1e1bd0333578/builds)의 빌드 목록에서 각각 **테스트 중**을 확인했다. 내부 2명, 외부 2명이며 기존 공개 링크의 한도는 30명이다.

앱과 dSYM의 UUID가 일치하고 배포 서명에 운영 푸시 권한이 포함됐다. Apple은 FirebaseAnalytics와 GoogleAppMeasurement 두 라이브러리의 dSYM 누락과 2027년 4월부터 적용할 iOS 27 SDK 요건을 경고했다.

2026년 12월 27일 운영 Firebase 프로젝트 `aimasho`의 `sharedDiary`만 업데이트했다. [친구 목록에서 추가 초대](./shared-diaries.md#같은-친구들과-다시-쓰기)는 새 일기와 기존 공동 일기에서 모두 지원한다. 친구별 사진첩에서 일기를 만들면 수락 대기 중에도 그 사진첩에 나타난다. 초대한 사람에게 대기 중인 친구 이름을 표시한다. 친구의 수락 전에는 공동 일기의 사진을 공유하지 않는다.

로컬 Firebase 에뮬레이터에서 Swift 테스트 150개와 HTTP 시나리오 17개를 통과했다. iOS에서는 친구 1명 자동 초대, 모임 전체 초대, 기존 일기에 추가 초대, 초대함에서 수락, 친구 선택 변경 및 취소를 테스트 계정으로 확인했다.

친구 이름을 안내 문구에 넣기 전에는 초대 관련 iOS 화면 검사 5개가 모두 통과했다. 최종 소스에서 한 명 자동 초대와 기존 일기 추가 초대, 첫 실행 알림 검사는 다시 통과했다. 모임 초대와 설정에서 친구 선택 검사는 이름 입력란 포커스와 시뮬레이터 실행 오류가 발생해 재확인을 마치지 못했다.

iOS 26.5 시뮬레이터의 새 설치에서 사용 분석을 거절한 뒤 로그인 전에 iOS 알림 권한 창이 떴다. 알림을 거절하고 게스트로 들어가 기기 설정에서 다시 허용하자 앱에 반영됐다. 앱에서 알림을 끄고 재실행해도 선택이 유지됐고 권한 창이 반복되지 않았다.

이 시뮬레이터에서는 기기 설정 버튼을 눌렀을 때 설정 첫 화면이 열렸다. 실제 iPhone에서는 [알림 설정](./shared-diaries.md#iphone-알림) 버튼의 도착 화면과 공동 일기 참여 후 친구가 남긴 한마디의 푸시 수신을 확인해야 한다.

### 빌드 14

2026년 12월 27일 11시 04분(일본 시간)에 [DiaryRoll 1.0.0 (14)](https://appstoreconnect.apple.com/teams/5018427e-1e8b-4920-b70b-6cde5f5b3c86/apps/6848431080/testflight/ios/ad1658b4-08cf-4e4a-82ac-9a89f1e47a52)를 업로드했다. 수출 규정 답변과 일본어 테스트 안내를 저장하고 테스터 자동 알림을 켠 상태로 외부 베타 심사에 제출했다.

[내부 그룹](https://appstoreconnect.apple.com/teams/5018427e-1e8b-4920-b70b-6cde5f5b3c86/apps/6848431080/testflight/groups/ee349b7c-4a91-43cb-a83e-e5058e8521a8/builds)과 [외부 그룹](https://appstoreconnect.apple.com/teams/5018427e-1e8b-4920-b70b-6cde5f5b3c86/apps/6848431080/testflight/groups/3a2e7305-c515-4f70-a9dd-1e1bd0333578/builds) 모두 빌드 14가 **테스트 중**으로 표시됐다. 당시 테스터는 내부 2명, 외부 2명이었다. 외부 공개 링크 한도는 30명으로 유지했다.

이번 빌드에는 혼자 쓰던 일기에 친구 초대, 사진 자르기와 배치, 다이어리 설정과 하단 여백 개선, 알림함과 사진 푸시, 페이지·사진별 장소 입력과 사진 위치 조회를 포함했다.

[운영 함수 두 개](./firebase-operations.md#빌드-14-운영-업데이트)를 업데이트했다. Swift 테스트 177개, 서버 단위 테스트 76개, 에뮬레이터 시나리오 28개를 통과했다. 시뮬레이터에서 사진 푸시를 눌러 이동한 사진의 현재 페이지가 열리는지 확인했다. 실제 기기의 운영 APNs 수신은 별도 확인이 필요하다.

앱 본체와 dSYM의 UUID가 일치한다. Apple은 FirebaseAnalytics와 GoogleAppMeasurement의 dSYM 누락 및 2027년 4월부터 적용할 iOS 27 SDK 요건을 경고했다.

### 빌드 15

`1.0.0 (15)`에서는 같은 일기 안에서 촬영 날짜와 시각을 함께 사용한다. 기존 사진은 시작일에 두고 사용자가 날짜를 직접 고칠 수 있게 했다. 공동 일기의 날짜 구분에는 `sharedDiary`와 `sendDiaryActivity`가 모두 필요하다. [구버전 동작](./api-contracts.md#diaryroll-photo-dates)을 확인하고 같은 계정의 기기를 모두 업데이트한다.

1. 같은 일기에 첫날 00:57과 00:58, 다음 날 00:32 사진을 추가한다. 첫날에는 두 장, 다음 날에는 한 장이 표시되고 저장 직후 다음 날 페이지가 열리는지 확인한다.
2. 사진을 열고 시각을 유지한 채 날짜만 바꾼다. 사진이 해당 날짜로 이동하고 원래 날짜의 제목, 한마디와 스티커가 남아 있는지 확인한다.
3. 초대받은 기기에서 일기를 다시 열고 날짜별 페이지와 사진 순서를 확인한다. 알림과 리캡에서도 해당 날짜의 사진이 표시되는지 확인한다.

### 다음 빌드

아래 `16`은 이후 빌드 번호의 예시다. [App Store Connect의 해당 버전](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)에서 이미 사용한 번호보다 큰 빌드 번호를 지정한다.

```bash
bash scripts/testflight.sh upload-external 16
```

이 명령은 매번 새 Release 아카이브를 만든다. 앱 서명, Apple 로그인 권한, Associated Domains, 팀, 앱 연결 파일의 App ID, 번들 ID, 버전, Firebase 키를 검사한 뒤 선택한 방식으로 업로드한다. 빌드 번호는 이 실행에만 적용하며 Xcode의 자동 번호 변경을 끈다. 아카이브는 `build/TestFlight/` 아래 실행별 폴더에 보관한다.

| 확인 범위 | 실행 명령 |
| --- | --- |
| 로컬 설정과 권한 파일만 확인 | `bash scripts/testflight.sh check` 또는 `bash scripts/testflight.sh` |
| 기기용 서명과 아카이브 검사까지 실행 | `bash scripts/testflight.sh archive 16` |
| 검사, 아카이브, 내부 테스트 전용 업로드 | `bash scripts/testflight.sh upload 16` |
| 검사, 아카이브, 외부 테스트 가능 업로드 | `bash scripts/testflight.sh upload-external 16` |

`check`는 Apple 계정 권한과 서버의 Firebase 제공자 활성화 여부까지 확인하지 않는다. `archive`와 두 업로드 명령은 자동 서명을 위해 프로비저닝 업데이트를 허용한다. 서명에 실패하면 Xcode의 Signing & Capabilities에서 팀, App ID, Sign in with Apple 권한과 프로파일을 확인한다. 업로드 중 연결이 끊기면 같은 번호로 재시도하기 전에 App Store Connect에서 처리 상태를 확인한다.

### 아카이브 서명이 실패할 때

| Xcode 메시지 | 확인 순서 |
| --- | --- |
| `missing Xcode-Token` 또는 `No Accounts` | Xcode → Settings → Apple Accounts에서 배포 팀 계정으로 다시 로그인한다. 브라우저의 App Store Connect 로그인과는 별개다. |
| `No signing certificate "iOS Development" found` | 로그인 후 Apple Accounts에서 팀을 선택하고 Manage Certificates에서 개인 키가 있는 Apple Development 인증서를 확인한다. 필요하면 + 버튼으로 발급한다. |
| `iOS Team Provisioning Profile: *`에 Apple 로그인 권한이 없음 | Aimasho 타깃 → Signing & Capabilities에서 배포 팀, 자동 서명과 Sign in with Apple을 확인한다. Apple Developer에서 해당 팀의 `app.aimasho.diary`에 기능을 켜고 전용 프로파일을 갱신한다. |

오류를 해결하면 `bash scripts/testflight.sh archive 14`으로 먼저 서명을 확인한다. 이 단계에서는 빌드를 업로드하지 않는다.

## 설치 및 확인

1. [TestFlight](https://appstoreconnect.apple.com/apps/6848431080/testflight)에서 업로드한 버전과 빌드 번호를 찾는다. Apple의 처리 완료와 **Internal** 표시 유무를 확인하고, 수출 규정 준수 질문이 나오면 앱의 실제 암호화 사용에 맞게 답한다.
2. [내부 테스트 그룹](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers)에 빌드를 추가한다. 내부 테스터는 해당 앱에 접근할 수 있는 App Store Connect 사용자다. `aimasho Internal`은 자동 배포를 끈 그룹으로 빌드를 직접 선택한다.
3. iCloud에 로그인하고 이중 인증을 활성화한 iPhone에서 TestFlight로 설치한다. 처음 열 때 Apple 가입·로그인 안내와 게스트 버튼이 표시되는지 확인한다. Apple 인증을 취소해도 첫 화면에 머무르는지, 로그인 없이 시작한 뒤 재실행하면 홈으로 진입하는지 확인한다.
4. Apple 로그인 후 이름이 없는 계정에는 홈보다 먼저 이름 입력 화면이 나타나는지 확인한다. 1~12자로 저장한 뒤 재실행하고 설정에서 이름을 바꾼다. 새 공동 일기와 초대를 수락할 때 바꾼 이름이 표시되고 이전 일기는 기존 이름을 유지해야 한다.
5. 익명 상태에서 만든 공동 일기를 Apple 계정에 연결한다. Firebase Authentication에서 같은 UID에 Apple 제공자가 추가되었는지, 앱을 다시 열어도 이전 사진과 한마디를 편집할 수 있는지 확인한다.
6. 테스트 계정과 샘플 사진으로 초대 링크, 사진 4장, 한마디 이동을 확인한다. 사진 상세와 길게 누르기에서 각각 삭제를 취소한 뒤 다시 삭제한다. 본인이 올린 사진만 두 기기의 공동 일기에서 사라지고 사진 앱의 원본은 남아 있어야 한다.
7. 같은 시간대에 사진 6장을 넣는다. 첫 페이지에 4장이 보일 때 스크롤해도 하단 오른쪽 ‘페이지 삭제’가 고정돼 있는지 확인한다. 이 버튼을 눌렀다가 취소한 뒤 같은 버튼을 다시 눌러 첫 페이지를 지운다. 뒤의 두 장과 다른 시간대의 사진이 남아야 한다. 공동 일기에서는 친구의 사진이나 한마디가 영향을 받는 페이지를 삭제할 수 없는지 확인한다.
8. 가입 화면에서 그림을 고르고 게스트는 ‘설정 → 내 프로필 → 내 아이콘 변경’에서 사진을 선택한다. 저장 후 재실행해 선택이 유지되는지, 취소하면 이전 아이콘이 남는지 확인한다. 두 계정 모두 ‘기본으로 → 저장’으로 초기화한다. 아이콘을 바꾸거나 지울 때마다 상대 기기에서 기존 공동 일기를 다시 열어 해당 작성자의 아이콘만 바뀌는지 확인한다.
9. 테스트용 개인 앨범을 홈과 사진첩의 표지 톱니바퀴, 일기 오른쪽 위 ‘다이어리 설정’에서 열어 본다. 일기 안에서는 한 번 누르면 설정이 바로 열려야 한다. 이름과 날짜를 바꿔 저장하고 다시 열어 달력 날짜와 사진 시각을 확인한다. 삭제를 취소하면 앨범이 남고, 확인하면 선택한 앨범만 사라져야 한다.
10. 테스트 계정 두 개로 공동 앨범을 만든다. 만든 사람만 이름·날짜를 바꿀 수 있고 두 기기에 반영되는지 확인한다. 상대 기기를 오프라인으로 전환해 한마디를 추가한 뒤 만든 사람이 ‘앨범 삭제 → 모두에게서 삭제’를 확인한다. 기존 초대 링크가 무효가 되고, 상대 기기에서 다시 동기화하면 공동 앨범이 사라지며 미전송 한마디는 개인 일기에 남아야 한다.
11. 세 장짜리 페이지에서 아래 사진을 길게 눌러 위의 넓은 사진으로 끌어 놓는다. 다시 열었을 때와 저장한 페이지, 다른 참여자의 기기에서 배치가 같은지 확인한다. 짧게 누르면 상세가 열리고 빠르게 옆으로 밀면 페이지가 넘어가야 한다. 길게 누르고 제자리에서 손을 떼면 자리 바꾸기와 본인 사진의 삭제 메뉴가 표시된다.

12. 같은 초대 링크를 서로 다른 두 계정에서 수락한다. 두 친구의 모임 사진첩에서 **새 일기 만들고 초대**를 누른 다음 두 친구의 홈에 같은 초대가 나타나는지 확인한다. 한 명은 수락하고 다른 한 명은 거절해 참여자 목록을 확인한다.
13. 프로필 및 일기 사진을 자르고 다시 열어 저장된 범위를 확인한다. 페이지를 짧게 끌었다 놓으면 제자리로 돌아오고 길게 밀면 옆 장으로 넘어가야 한다.
14. 운영 알림 함수 배포 후 권한을 허용한 두 iPhone에서 한마디와 스티커를 추가한다. 상대방만 알림을 받는지, 알림을 누르면 해당 일기가 열리는지, 위치 이동과 문구 수정에는 추가 알림이 없는지 확인한다.

15. 빌드 11 이후의 새 설치에서 분석 동의창이 한 번 표시되는지 확인한다. 거절해도 게스트로 일기를 만들 수 있어야 한다. **설정 → 개인정보**에서 허용과 중단을 선택하고 재실행해도 선택이 유지되는지 확인한다. 빌드 11에서 직접 선택한 기기에는 다시 묻지 않는다. [분석 이벤트와 검증 범위](./analytics.md)를 참고한다.
16. 화면 분석을 포함한 빌드에서 동의한 테스트 기기로 새 일기를 만들고 사진 자르기를 취소한 뒤 원본을 추가한다. [테스트 기록](./analytics.md#시뮬레이터에서-확인한-순서)과 비교해 `screen_view`가 사진 추가 → 자르기 → 사진 추가 순서로 기록되고 `diary_photo_added`가 한 번 발생하는지 확인한다. 분석을 중단한 뒤에는 추가 이벤트가 발생하지 않아야 한다. 시뮬레이터용 모의 수신기와 실제 GA4 수신을 구분해 확인한다.
17. 빌드 13 새 설치에서 사용 분석을 허용한 경우와 거절한 경우 모두 로그인 전에 [알림 권한 창](./shared-diaries.md#iphone-알림)이 이어서 한 번만 뜨는지 확인한다. 공동 일기가 없는 게스트로 **설정 → 공동 일기 알림**을 연다. 알림을 허용했다면 껐다 켤 수 있어야 하고, 거절했다면 기기 설정에서 다시 허용한 뒤 앱에 돌아왔을 때 상태가 반영되어야 한다. 앱을 다시 열거나 공동 일기에 참여할 때 권한 창이 반복되지 않아야 한다.
18. 친구 한 명의 사진첩에서 **새 일기 만들고 초대**를 누른다. 그 친구의 홈에만 초대가 도착하고, 수락 전에도 만든 사람의 친구별 사진첩에 일기가 남는지 확인한다. 일기 위쪽에서 **친구 초대 → 친구 목록에서 추가**로 다른 친구를 초대한다. 두 친구가 같은 일기에 한 번씩 초대되고, 거절하거나 24시간이 지난 초대의 자리가 비는지 확인한다.

### 빌드 14 검증

다음 항목은 새 초대 흐름과 페이지·사진별 장소, 사진 알림을 포함한 빌드에서 확인한다. 위 목록의 친구·모임 사진첩 버튼도 이 빌드의 문구를 사용한다. 공동 일기의 장소 동기화와 사진 알림은 [두 함수를 업데이트한 서버](./firebase-operations.md#빌드-14-운영-업데이트)에 연결해 검사한다.

1. **새 일기 → 일기 만들기**로 두 권을 만들고 각기 다른 테스트용 사진과 장소, 한마디를 넣는다. 한 권에서만 **친구 초대**를 열었다가 공유 확인 전에 닫는다. 초대가 전송되지 않고 두 권 모두 그대로 남아야 한다.
2. 같은 일기의 **다이어리 설정 → 친구 목록이나 링크로 초대**에서 기존 내용을 공유한다는 안내를 확인한다. **친구 목록에서 추가**로 한 명만 고르고 **선택한 친구에게 초대 보내기**를 누른다. 사진첩 분류에만 추가한 친구에게는 초대가 가지 않고, 초대를 받은 사람도 수락 전에는 사진·한마디·장소를 볼 수 없어야 한다.
3. 수락 후 두 기기에서 같은 한 권의 기존 사진과 배치, 한마디, 장소를 확인한다. 다른 일기는 상대방 사진첩에 나타나지 않아야 한다. 앱을 다시 열어도 원래 일기가 중복되지 않고 새로 쓴 한마디가 양쪽에 보이는지 확인한다. 참여자는 추가 초대와 앨범 삭제를 할 수 없어야 한다.
4. 다른 테스트용 일기에서 표지 톱니바퀴로 초대 화면을 열고 **이 일기의 초대 링크 만들기**를 누른다. 링크나 QR로 수락한 친구가 해당 일기에만 참여하는지 확인한다. 새 일기 작성 중의 초대 버튼과 홈 상단 초대 아이콘 → **기존 일기에 초대**도 확인한다.
5. GPS 정보가 있는 테스트 사진과 없는 사진을 함께 고른다. **사진 위치로 장소 채우기**를 눌렀을 때만 도시를 조회하고 직접 쓴 이름과 지운 이름은 덮어쓰지 않아야 한다. 결과가 없을 때의 직접 입력, 검색 중단, 추가 전 수정과 삭제를 확인한다.
6. 같은 시간대에 사진 다섯 장을 넣는다. 첫 페이지 핀에서 사진의 장소를 복사하고 두 번째 페이지는 Apple 지도에서 다른 곳을 고른다. 사진 상세에서 장소를 바꿔도 페이지에 복사한 장소는 그대로여야 한다. 일기·페이지·사진에 적은 장소를 각각 사진첩에서 검색하고 페이지·리캡 이미지에 이름이 자동으로 표시되지 않는지 확인한다.
7. 참여자가 페이지 장소는 바꿀 수 있고 다른 사람 사진의 장소와 일기 한 권의 장소는 바꿀 수 없는지 확인한다. 구버전 앱에서 시각과 장면 제목을 수정한 뒤에도 장소가 남아야 한다. 첫 페이지를 삭제할 수 있는 구성에서 삭제한 뒤 두 번째 페이지의 장소가 첫 페이지로 이동하는지 양쪽 기기에서 확인한다.
8. 두 iPhone에서 **설정 → 일기 알림 → 사진·한마디·스티커**를 켠다. 한 사람이 촬영 시간대가 다른 사진 세 장을 같은 일기에 90초 안에 연달아 올리면 상대방만 푸시 한 건을 받고 알림함에는 세 장이 표시되어야 한다. 푸시를 누르면 처음 올린 사진, 알림함 항목을 누르면 마지막으로 올린 사진의 페이지가 열리는지 확인한다.
9. 촬영 시각·장소·배치를 바꾸거나 사진을 삭제해도 푸시가 오지 않아야 한다. 상대방이 일기 알림을 끈 뒤 새 묶음에 해당하는 사진을 올리면 알림함에만 표시되는지 확인한다.

[개인정보 매니페스트](../Aimasho/Support/PrivacyInfo.xcprivacy)는 UserDefaults, 계정별 공동 일기 데이터와 알림용 식별자 외에 선택적 분석에 쓰이는 기기 식별자, 제품 상호작용, 대략적인 위치를 선언한다. 공동 일기에 저장하는 도시 이름은 대략적인 위치의 앱 기능 용도에도 포함한다. 사진 좌표와 장소 이름은 분석 이벤트에 넣지 않는다. 업로드 전에 Xcode 개인정보 보고서와 [Google Analytics의 수집 항목](https://support.google.com/analytics/answer/10285841)을 검토하고 App Store Connect의 개인정보 답변과 개인정보 처리방침이 실제 사용 방식과 일치하는지 확인한다.

## 외부 테스트 초대

1. [테스트 정보](https://appstoreconnect.apple.com/apps/6848431080/testflight/test-info)에 일본어 앱 설명, 피드백 이메일, Apple 심사 연락처를 입력한다. 피드백 이메일은 테스터에게 보일 수 있다. 게스트로 시작할 수 있어 필수 로그인은 해제하고 심사 메모에 게스트 진입 방법을 적는다.
2. [외부 테스트 그룹](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers) `aimasho External`에 **Internal** 표시가 없는 빌드를 추가하고 테스트 항목을 작성해 TestFlight 베타 심사를 요청한다. 내부 전용으로 업로드한 빌드는 외부용으로 전환할 수 없다.
3. 베타 심사가 완료되면 지정한 이메일로 초대하거나 대상 인원에 맞춰 공개 링크의 참여 한도를 설정한다. 공개 링크는 다른 사람에게 전달될 수 있다. TestFlight 설치 링크와 앱 안에서 발급하는 공동 일기 초대 링크는 별개다.

## 공개 출시 전 확인

Apple 설정에서 로그인 권한을 철회하면 앱에서 재인증을 요청하는지 확인한다. 현재 앱의 로그아웃은 기기에 보관한 계정 정보를 정리한다. 공개 출시 전에는 [Apple 계정 삭제 안내](https://developer.apple.com/help/app-review/guideline-reference/5-1-1-account-deletion)에 따라 앱 내 계정 삭제 요청, Apple 토큰 철회, 서버의 사용자 데이터 정리와 공동 일기 소유권 처리를 추가로 구현하고 검증해야 한다.
