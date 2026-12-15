# aimasho

친구와 함께한 하루를 시간대별 사진 일기로 기록하고, 각자 고른 대표 사진으로 리캡을 만드는 SwiftUI 앱입니다. 한국어와 일본어를 지원하며 일기와 사진은 기기에 저장됩니다.

## SwiftUI 앱 실행

[Aimasho.xcodeproj](./Aimasho.xcodeproj)를 Xcode에서 열고 기기에 맞는 스킴을 선택한 뒤 ⌘R을 누릅니다.

| 기기 | 스킴 | 지원 버전 |
| --- | --- | --- |
| iPhone · iPad | `Aimasho` | iOS · iPadOS 17 이상 |
| Mac | `AimashoMac` | macOS 14 이상 |

Mac에서는 저장소 루트에서 `swift run Aimasho`로 실행하거나 `swift test`로 단위 테스트를 실행할 수 있습니다. iOS 화면 테스트는 Xcode에서 `Aimasho` 스킴과 시뮬레이터를 선택하고 ⌘U를 누릅니다.

[앱 사용법과 개발 가이드](./docs/apple-native.md)에서 사진 일기 만들기, 리캡 저장, 약속 관리와 프로젝트 설정을 확인할 수 있습니다.

## Firebase 백엔드

[Cloud Functions](./functions/src/index.ts)에서 약속, 투표, 장소 추천, 정산, 알림, 모임별 글을 처리합니다. [Firebase 설정](./firebase.json)과 [Firestore 규칙 및 인덱스](./firebase/)를 함께 관리합니다. 현재 Swift 앱은 로컬 저장 방식이며 이 서버와 동기화하지 않습니다.

Node.js 22에서 저장소 루트와 Functions의 의존성을 각각 설치하고 검사합니다.

```sh
npm ci
npm --prefix functions ci
npm run check
npm test
```

[API 연동 가이드](./docs/API-연동-가이드.md)에 에뮬레이터 실행 방법과 배포 범위를, [API 명세](./docs/api-contracts.md)에 요청과 응답 예시를 정리했습니다.
