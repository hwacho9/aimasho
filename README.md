# aimasho

외출 중 찍은 사진이 시간순으로 붙는 한·일 사진 다이어리입니다. 홈에서 바로 찍거나 최근 일기, 사진 달력, 지난 추억을 열어 보세요. 일기 속 사진과 스티커는 한 장의 리캡으로 저장할 수 있습니다.

일기에 친구를 지정하면 홈에 **친구별 사진첩**이 나타납니다. 한 명을 누르면 그 친구와 함께한 모든 일기를, 모임을 누르면 같은 멤버끼리 만난 날을 모아 봅니다. 자주 보는 사진첩을 고정하거나 같은 멤버로 다음 일기를 시작할 수 있습니다.

홈 상단의 사람 두 명과 + 아이콘을 누르면 **함께 쓰는 일기**를 만들거나 참여할 수 있습니다. 초대 화면에서 링크와 QR을 자동으로 준비합니다. 공동 일기를 열고 찍은 사진은 한 페이지에 네 장까지 모입니다. 한마디를 사진 위나 여백에 끌어다 놓을 수 있습니다. 12시 10분과 12시 45분은 12시 페이지에 함께 보이고 13시부터 새 시간대로 넘어갑니다.

[데이터베이스 ERD와 접근 권한](./docs/database.md) · [친구 초대와 공동 일기 설정](./docs/shared-diaries.md) · [핵심 사용자와 전체 화면 흐름](./docs/diary-product.md) · [사용법과 개발 가이드](./docs/apple-native.md)

## SwiftUI 앱 실행

[Aimasho.xcodeproj](./Aimasho.xcodeproj)를 Xcode에서 열고 기기에 맞는 스킴을 선택한 뒤 ⌘R을 누릅니다.

| 기기 | 스킴 | 지원 버전 |
| --- | --- | --- |
| iPhone · iPad | `Aimasho` | iOS · iPadOS 17 이상 |
| Mac | `AimashoMac` | macOS 14 이상 |

Mac에서는 저장소 루트에서 `swift run Aimasho`로 실행하거나 `swift test`로 단위 테스트를 실행할 수 있습니다. iOS 화면 테스트는 Xcode에서 `Aimasho` 스킴과 시뮬레이터를 선택하고 ⌘U를 누릅니다.

## Apple 로그인과 TestFlight

홈의 **설정 → 내 계정**에서 Apple로 로그인합니다. 기존 공동 일기는 연결에 동의한 뒤 같은 사용자 ID로 이어서 쓸 수 있습니다. 개인 일기는 이 기기에 남습니다.

iOS 서명과 Firebase 제공자 설정, 내부 테스트 빌드 업로드 순서는 [TestFlight 가이드](./docs/testflight.md)를 참고하세요. Mac에서 `bash scripts/testflight.sh check`로 로컬 설정을 확인할 수 있습니다. PR 빌드는 서명 없이 컴파일과 테스트만 실행합니다.

## Firebase 백엔드

기존 [Cloud Functions](./functions/src/index.ts), [Firebase 설정](./firebase.json), [Firestore 규칙 및 인덱스](./firebase/)를 보존했습니다. 개인 일기는 기기에 보관합니다. 사용자가 생성하거나 참여한 공동 일기만 `sharedDiary` 함수로 동기화합니다. iOS 앱의 운영 설정은 Git에서 제외한 `Config/Local.xcconfig`에 둡니다. 프로젝트를 새로 받은 기기에서는 [연결 방법](./docs/shared-diaries.md)을 확인하세요. 기기별 익명 계정으로 시작할 수 있으며, iOS 설정에서 Apple 계정을 연결하면 다른 기기에서도 공동 일기를 복구할 수 있습니다.

Node.js 22에서 저장소 루트와 Functions의 의존성을 각각 설치하고 검사합니다.

```sh
npm ci
npm --prefix functions ci
npm run check
npm test
```

[API 연동 가이드](./docs/API-연동-가이드.md)에 에뮬레이터 실행 방법과 배포 범위를, [API 명세](./docs/api-contracts.md)에 요청과 응답 예시를 정리했습니다.
