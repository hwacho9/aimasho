# aimasho iOS 내부 테스트 배포

앱 번들 ID는 `app.aimasho.diary`이고 Xcode 프로젝트와 iOS 스킴은 모두 `Aimasho`다. [배포 스크립트](../scripts/testflight.sh)는 **TestFlight 내부 테스트 전용** 빌드를 올린다. 이 빌드는 외부 테스터나 App Store 심사에 사용할 수 없다. 자동 배포가 켜진 내부 그룹에는 Apple의 빌드 처리 후 배포될 수 있으므로 업로드 전에 그룹 설정을 확인한다.

## 최초 설정

1. **Apple Developer**의 [Identifiers](https://developer.apple.com/account/resources/identifiers/list)에서 유료 Apple Developer Program 팀의 명시적 App ID `app.aimasho.diary`를 확인한다. [Sign in with Apple](https://developer.apple.com/help/account/capabilities/about-sign-in-with-apple)을 활성화한다. 처음 등록하는 독립 앱이면 기본 App ID로 설정한다.
2. [Firebase 인증 설정](https://console.firebase.google.com/project/aimasho/authentication/providers)에서 익명 인증을 유지하고 Apple 제공자를 켠다. iOS 앱 등록의 번들 ID도 확인한다. [Firebase의 Apple 설정](https://firebase.google.com/docs/auth/ios/apple)에 따라 OAuth 코드 교환과 토큰 철회를 설정할 때는 Services ID, Team ID, Apple 로그인용 Key ID와 전용 개인 키를 Firebase에 등록한다. 이 프로젝트의 반환 URL은 `https://aimasho.firebaseapp.com/__/auth/handler`다.
3. [App Store Connect](https://appstoreconnect.apple.com/apps)에서 같은 팀과 번들 ID의 iOS 앱을 찾는다. 처음이라면 [새 앱 레코드](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app/)를 만든다. 기본 언어, 앱 이름, 조직 내 고유 SKU가 필요하다. 표시 이름과 SKU는 프로젝트 소유자가 결정한다.
4. Mac에 [Xcode 26 이상과 iOS 26 이상 SDK](https://developer.apple.com/support/upcoming-requirements/?id=02032026a)를 설치하고 Xcode 설정의 Apple Accounts에 해당 팀 계정을 추가한다. `xcodebuild -version`과 `xcrun --sdk iphoneos --show-sdk-version`으로 현재 경로의 도구를 확인한다. Xcode를 여러 개 설치했다면 `DEVELOPER_DIR`로 선택할 수 있다.
5. 저장소 루트에서 Git 추적 대상에서 제외된 `Config/Local.xcconfig`에 [공동 일기 가이드](./shared-diaries.md)의 iOS 클라이언트 API 키와 서명 팀 ID를 넣는다. 키 값은 Firebase 프로젝트 설정의 **해당 iOS 앱**에서 받는다. 이 스크립트는 Release 설정과 빌드된 앱에서 같은 키를 확인한다.

```xcconfig
AIMASHO_FIREBASE_API_KEY = <Firebase iOS API 키>
DEVELOPMENT_TEAM = <Apple 개발 팀 ID>
```

Xcode 계정 대신 [App Store Connect 팀 API 키](https://developer.apple.com/videos/play/wwdc2021/10204/)를 사용할 수도 있다. 이 경우 환경 변수 `ASC_KEY_PATH`에 저장소 밖의 .p8 파일 절대 경로, `ASC_KEY_ID`와 `ASC_ISSUER_ID`에 해당 키의 ID와 발급자 ID를 지정한다. 세 변수를 모두 비우면 Xcode 계정을 사용한다. 서명과 업로드에 필요한 팀 권한이 있어야 한다. Apple 로그인용 키와 App Store Connect 업로드용 키는 용도가 다르다. 두 개인 키 모두 앱, Git, 채팅에 넣지 않는다.

## 내부 테스트 빌드 올리기

저장소 루트에서 다음 명령을 실행한다. `2`는 예시다. [App Store Connect의 해당 버전](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)에서 이미 사용한 번호보다 큰 빌드 번호를 지정한다.

```bash
bash scripts/testflight.sh upload 2
```

이 명령은 매번 새 Release 아카이브를 만든다. 앱 서명, Apple 로그인 권한, 팀, 번들 ID, 버전, Firebase 키를 검사한 뒤 내부 테스트 전용으로 업로드한다. 빌드 번호는 이 실행에만 적용하며 Xcode의 자동 번호 변경을 끈다. 아카이브는 `build/TestFlight/` 아래 실행별 폴더에 보관한다.

| 확인 범위 | 실행 명령 |
| --- | --- |
| 로컬 설정과 권한 파일만 확인 | `bash scripts/testflight.sh check` 또는 `bash scripts/testflight.sh` |
| 기기용 서명과 아카이브 검사까지 실행 | `bash scripts/testflight.sh archive 2` |
| 검사, 아카이브, 내부 테스트 업로드 | `bash scripts/testflight.sh upload 2` |

`check`는 Apple 계정 권한과 서버의 Firebase 제공자 활성화 여부까지 확인하지 않는다. `archive`와 `upload`는 자동 서명을 위해 프로비저닝 업데이트를 허용한다. 서명에 실패하면 Xcode의 Signing & Capabilities에서 팀, App ID, Sign in with Apple 권한과 프로파일을 확인한다. 업로드 중 연결이 끊기면 같은 번호로 재시도하기 전에 App Store Connect에서 처리 상태를 확인한다.

## 설치 및 확인

1. App Store Connect의 앱 → TestFlight에서 업로드한 버전과 빌드 번호를 찾는다. Apple의 처리 완료와 **Internal** 표시를 확인하고, 수출 규정 준수 질문이 나오면 앱의 실제 암호화 사용에 맞게 답한다.
2. [내부 테스트 그룹](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers)에 빌드를 추가한다. 내부 테스터는 해당 앱에 접근할 수 있는 App Store Connect 사용자다. 일반 친구에게 테스트 링크를 공유하려면 별도의 외부 테스트용 빌드가 필요하다.
3. iCloud에 로그인하고 이중 인증을 활성화한 iPhone에서 TestFlight로 설치한다. 앨범과 테스트용 사진을 준비하고 Apple 로그인 창을 취소한 뒤 기존 자료가 유지되는지 확인한다.
4. 익명 상태에서 만든 공동 일기를 Apple 계정에 연결한다. Firebase Authentication에서 같은 UID에 Apple 제공자가 추가되었는지, 앱을 다시 열어도 이전 사진과 한마디를 편집할 수 있는지 확인한다.
5. 친구 계정과 초대 링크, 사진 4장, 한마디 이동을 확인한다. 개인 일기 사진은 기기에 저장된다. 테스트에는 전용 계정과 샘플 사진을 사용한다.

[개인정보 매니페스트](../Aimasho/Support/PrivacyInfo.xcprivacy)는 기기별 설정 저장에 쓰는 UserDefaults와 계정별 공동 일기에서 처리하는 사용자 ID, 별명, 사진, 일기 내용을 선언한다. 업로드 전에 Xcode의 개인정보 보고서를 확인하고 App Store Connect의 개인정보 답변과 실제 운영 환경의 데이터 처리가 일치하는지 확인한다.

## 공개 출시 전 확인

이 배포 경로는 내부 테스트용이다. Apple 설정에서 로그인 권한을 철회하면 앱에서 재인증을 요청하는지 확인한다. 현재 앱의 로그아웃은 기기에 보관한 계정 정보를 정리한다. 공개 출시 전에는 [Apple 계정 삭제 안내](https://developer.apple.com/help/app-review/guideline-reference/5-1-1-account-deletion)에 따라 앱 내 계정 삭제 요청, Apple 토큰 철회, 서버의 사용자 데이터 정리와 공동 일기 소유권 처리를 추가로 구현하고 검증해야 한다.
