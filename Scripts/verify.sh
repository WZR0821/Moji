#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
cd "${script_dir:h}"

if [[ -z "${JAVA_HOME:-}" ]]; then
  export JAVA_HOME="$(/usr/libexec/java_home -v 17)"
fi
./gradlew --max-workers=4 :core:testAndroidHostTest :androidApp:testDebugUnitTest :androidApp:assembleDebug :androidApp:lintDebug --console=plain

export DEVELOPER_DIR="$HOME/Downloads/Xcode-26.3.app/Contents/Developer"
if [[ -n "${MOJI_IOS_DESTINATION:-}" ]]; then
  xcodebuild test -parallel-testing-enabled NO -jobs 4 -project Moji.xcodeproj -scheme Moji \
    -destination "$MOJI_IOS_DESTINATION" \
    -derivedDataPath build/verification-ios CODE_SIGNING_ALLOWED=NO
else
  xcodebuild build -jobs 4 -project Moji.xcodeproj -scheme Moji \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath build/verification-ios CODE_SIGNING_ALLOWED=NO
  print "iOS 已编译；未运行模拟器测试。设置 MOJI_IOS_DESTINATION 后重跑可执行完整测试。"
fi
