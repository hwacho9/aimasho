#!/bin/bash
# Xcode 26+, macOS 기본 Bash 3.2. 외부 테스트는 upload-external로만 허용한다.
set +x
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
PATH="$PATH:/usr/libexec"

fail() { printf '오류  %s\n' "$1" >&2; exit 1; }
usage='bash scripts/testflight.sh check | archive <빌드 번호> | upload <빌드 번호> | upload-external <빌드 번호>'
mode=${1-check}
case "$mode" in
  check) [[ $# -le 1 ]] || fail "$usage" ;;
  archive|upload|upload-external)
    [[ $# -eq 2 && ${2-} =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || fail "$usage" ;;
  -h|--help) echo "$usage"; exit 0 ;;
  *) fail "$usage" ;;
esac

[[ $(uname -s) == Darwin ]] || fail 'Mac에서 Xcode로 실행하세요.'
xcode=$(xcodebuild -version) || fail 'xcode-select의 활성 개발자 경로를 확인하세요.'
sdk=$(xcrun --sdk iphoneos --show-sdk-version) || fail 'iOS SDK를 설치하세요.'
[[ $xcode =~ ^Xcode[[:space:]]([0-9]+) && ${BASH_REMATCH[1]} -ge 26 && ${sdk%%.*} -ge 26 ]] ||
  fail 'Xcode 26 이상과 iOS 26 이상 SDK가 필요합니다.'

sign=(-allowProvisioningUpdates)
if [[ -n ${ASC_KEY_PATH-}${ASC_KEY_ID-}${ASC_ISSUER_ID-} ]]; then
  [[ ${ASC_KEY_PATH-} == /* && -f ${ASC_KEY_PATH-} && -r ${ASC_KEY_PATH-} &&
      -n ${ASC_KEY_ID-} && -n ${ASC_ISSUER_ID-} ]] ||
    fail 'ASC_KEY_PATH(.p8 절대 경로), ASC_KEY_ID, ASC_ISSUER_ID를 모두 설정하세요.'
  sign+=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID"
         -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi

args=(-project Aimasho.xcodeproj -scheme Aimasho -configuration Release -destination 'generic/platform=iOS')
if [[ $mode != check ]]; then args+=("CURRENT_PROJECT_VERSION=$2"); fi

# 전체 설정에는 로컬 키가 포함되므로 터미널이나 파일에 남기지 않는다.
settings=$(xcodebuild "${args[@]}" -showBuildSettings -json) || fail 'Release 설정을 읽을 수 없습니다.'
extract() { printf '%s' "$settings" | plutil -extract "$1" raw -o - - 2>/dev/null; }
index=0
while true; do
  target=$(extract "$index.target") || fail 'Aimasho 타깃을 찾지 못했습니다.'
  [[ $target != Aimasho ]] || break
  index=$((index + 1))
done
setting() { extract "$index.buildSettings.$1" || true; }
plist() { PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true; }
bundle=app.aimasho.diary
team=$(setting DEVELOPMENT_TEAM)
key=$(setting AIMASHO_FIREBASE_API_KEY)
version=$(setting MARKETING_VERSION)
build=$(setting CURRENT_PROJECT_VERSION)
product=$(setting FULL_PRODUCT_NAME)
entitlements=$(setting CODE_SIGN_ENTITLEMENTS)
[[ $(setting PRODUCT_BUNDLE_IDENTIFIER) == "$bundle" ]] || fail 'Bundle ID가 일치하지 않습니다.'
[[ $product == DiaryRoll.app ]] || fail 'DiaryRoll 앱의 제품 이름을 확인하세요.'
[[ $(setting CODE_SIGN_STYLE) == Automatic && $team =~ ^[A-Z0-9]{10}$ ]] ||
  fail 'Config/Local.xcconfig의 DEVELOPMENT_TEAM과 자동 서명을 확인하세요.'
[[ $key =~ ^AIza[A-Za-z0-9_-]{35}$ ]] || fail 'Config/Local.xcconfig의 iOS Firebase API 키를 확인하세요.'
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $build =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] ||
  fail 'MARKETING_VERSION 또는 CURRENT_PROJECT_VERSION 형식이 올바르지 않습니다.'
[[ $mode == check || $build == "${2-}" ]] || fail '요청한 빌드 번호가 적용되지 않았습니다.'
[[ -f $entitlements && $(plist "$entitlements" com.apple.developer.applesignin:0) == Default ]] ||
  fail 'iOS 타깃의 Sign in with Apple 권한을 확인하세요.'
domain=applinks:aimasho-invite.web.app
[[ $(plist "$entitlements" aps-environment) == development ]] || fail 'iOS 푸시 알림 권한을 확인하세요.'
[[ $(plist "$entitlements" com.apple.developer.associated-domains:0) == "$domain" ]] ||
  fail '공동 일기 초대 링크 도메인을 확인하세요.'
unset settings
printf 'Release 설정 확인 완료  %s  %s (%s)\n' "$bundle" "$version" "$build"
[[ $mode != check ]] || exit 0

mkdir -p build/TestFlight
out=$(mktemp -d "$PWD/build/TestFlight/$build.XXXXXX")
archive="$out/Aimasho.xcarchive"
app="$archive/Products/Applications/$product"
echo "아카이브 생성 중  $archive"
xcodebuild -quiet "${args[@]}" "${sign[@]}" -archivePath "$archive" archive
codesign --verify --strict "$app"
plutil -lint "$app/PrivacyInfo.xcprivacy" >/dev/null || fail '완성된 앱의 개인정보 매니페스트를 확인하세요.'
codesign --display --entitlements - --xml "$app" > "$out/Signed.plist"
[[ $(plist "$out/Signed.plist" com.apple.developer.applesignin:0) == Default &&
   $(plist "$out/Signed.plist" com.apple.developer.team-identifier) == "$team" ]] ||
  fail '서명에 Apple 로그인 권한이나 올바른 팀 정보가 없습니다.'
[[ $(plist "$out/Signed.plist" com.apple.developer.associated-domains:0) == "$domain" &&
   $(plist "$out/Signed.plist" application-identifier) == "$(plutil -extract applinks.details.0.appIDs.0 raw -o - hosting-invite/.well-known/apple-app-site-association)" ]] ||
  fail '앱 서명과 초대 사이트의 Apple 연결 정보가 다릅니다.'
info="$app/Info.plist"
[[ $(plist "$info" CFBundleDisplayName) == DiaryRoll && $(plist "$info" CFBundleName) == DiaryRoll ]] ||
  fail '빌드된 앱의 표시 이름과 번들 이름을 확인하세요.'
[[ $(plist "$out/Signed.plist" aps-environment) =~ ^(development|production)$ ]] ||
  fail '아카이브 서명에 푸시 알림 권한이 없습니다.'
[[ $(plist "$info" CFBundleIdentifier) == "$bundle" &&
   $(plist "$info" CFBundleShortVersionString) == "$version" &&
   $(plist "$info" CFBundleVersion) == "$build" ]] || fail '앱 식별자 또는 버전이 변경되었습니다.'
[[ $(plist "$info" AimashoFirebaseAPIKey) == "$key" ]] || fail '완성된 앱의 Firebase 키가 다릅니다.'
unset key
echo '서명과 앱 설정을 확인했습니다.'
case "$mode" in
  upload) internal=true; audience='내부 전용' ;;
  upload-external) internal=false; audience='외부 테스트 가능' ;;
  *) exit 0 ;;
esac

cat > "$out/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$team</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>testFlightInternalTestingOnly</key><$internal/>
  <key>uploadSymbols</key><true/>
</dict></plist>
PLIST
printf 'TestFlight 빌드를 업로드합니다 (%s).\n' "$audience"
xcodebuild -quiet -exportArchive -archivePath "$archive" -exportPath "$out/Export" \
  -exportOptionsPlist "$out/ExportOptions.plist" "${sign[@]}"
echo '업로드가 완료되었습니다. App Store Connect에서 처리 결과와 테스트 그룹 배정을 확인하세요.'
