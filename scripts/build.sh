#!/bin/zsh
# 构建「直板也要玻璃」未签名/ad-hoc IPA
set -euo pipefail
# 全新 checkout 时 build/obj、build/swiftobj 为空，避免 zsh 的 nomatch 让 *.o 通配直接报错。
setopt null_glob
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# 允许 CI/外部注入已选好的 Xcode（如 setup-xcode）；本地缺省仍指向 /Applications/Xcode.app。
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
TARGET="arm64-apple-ios26.0"
MINVER="-miphoneos-version-min=26.0"
APPNAME="ZhiBanGlass"
BUILD="$ROOT/build"
VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
# 输出位置默认在仓库上一级；CI 可用 ZB_OUT 重定向到工作区内以便上传产物。
# ZB_MOCK_UPDATE=1 编译「模拟更新」测试包：检查更新固定返回假版本 v9.9.9，供验证弹窗/复制链接/下载进度。
MOCK="${ZB_MOCK_UPDATE:-0}"
OUT_SUFFIX=""
SWIFT_DEFINES=""
if [ "$MOCK" = "1" ]; then
  OUT_SUFFIX="_模拟更新"
  SWIFT_DEFINES="-D ZB_MOCK_UPDATE"
fi
OUT="${ZB_OUT:-$ROOT/../直板也要玻璃_${VERSION}${OUT_SUFFIX}.ipa}"

mkdir -p "$BUILD/obj" "$BUILD/swiftobj" "$BUILD/Payload/$APPNAME.app"
rm -f "$BUILD"/obj/*.o

echo "== 1/5 编译 Objective-C =="
for f in Sources/ObjC/*.m Sources/ObjC/IoSBosed/*.m; do
  [ -e "$f" ] || continue
  b="$(basename "$f" .m)"
  xcrun --sdk iphoneos clang -arch arm64 $MINVER -isysroot "$SDK" -fobjc-arc -fmodules -O2 \
    -I "$ROOT/Sources/ObjC" -I "$ROOT/Sources/ObjC/IoSBosed" \
    -Wno-deprecated-declarations -Wno-arc-performSelector-leaks -Wno-format \
    -c "$f" -o "$BUILD/obj/$b.o"
done

echo "== 2/5 编译 SwiftUI =="
(cd "$BUILD/swiftobj" && rm -f ./*.o && xcrun swiftc -sdk "$SDK" -target "$TARGET" -parse-as-library -O \
  -I "$ROOT/Sources/ObjC" -I "$ROOT/Sources/ObjC/IoSBosed" -import-objc-header "$ROOT/Sources/ZhiBanGlass-Bridging-Header.h" \
  -module-name "$APPNAME" ${=SWIFT_DEFINES} -Xfrontend -disable-sandbox -c "$ROOT"/Sources/Swift/*.swift)

echo "== 3/5 链接 =="
APP="$BUILD/Payload/$APPNAME.app"
rm -rf "$APP"
mkdir -p "$APP"
xcrun --sdk iphoneos clang -arch arm64 $MINVER -isysroot "$SDK" -o "$APP/$APPNAME" \
  "$BUILD"/obj/*.o "$BUILD"/swiftobj/*.o \
  -L "$SDK/usr/lib/swift" -Wl,-rpath,/usr/lib/swift \
  -framework UIKit -framework SwiftUI -framework Foundation -framework Security \
  -framework FileProvider -framework CoreGraphics -framework Combine -lz -lobjc -Wl,-ObjC

echo "== 4/5 组装应用包 =="
cp Resources/Info.plist "$APP/Info.plist"
cp Resources/OpenSourceNotice.txt "$APP/OpenSourceNotice.txt"
cp LICENSE "$APP/LICENSE"
cp Resources/AppLogo.png "$APP/AppLogo.png"
cp Resources/GitHubMark.png "$APP/GitHubMark.png"
cp Resources/CoolapkIcon.png "$APP/CoolapkIcon.png"
for ic in Resources/AppIcons/*.png; do
  [ -f "$ic" ] || continue
  base="$(basename "$ic" .png)"
  cp "$ic" "$APP/ModuleIcon_${base}.png"
done
xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$APP" --platform iphoneos \
  --target-device iphone --minimum-deployment-target 26.0 --app-icon AppIcon \
  --output-partial-info-plist "$BUILD/IconInfo.plist"
test -s "$APP/Assets.car"
/usr/libexec/PlistBuddy -c "Delete :CFBundleIcons" "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Merge '$BUILD/IconInfo.plist'" "$APP/Info.plist"
cp Resources/Assets.xcassets/AppIcon.appiconset/icon-180.png "$APP/AppIcon60x60@3x.png"
cp Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png "$APP/AppIcon1024.png"
cp Resources/XHS-activation-profile.json "$APP/XHS-activation-profile.json"
cp Resources/XHS-phone-profile.json "$APP/XHS-phone-profile.json"
cp Resources/AnimationManifest.json "$APP/AnimationManifest.json"
cp Resources/NativeIconManifest.json "$APP/NativeIconManifest.json"
if [ -d Resources/TabbarAnimation ]; then cp -R Resources/TabbarAnimation "$APP/TabbarAnimation"; fi
printf 'APPL????' > "$APP/PkgInfo"

echo "== 5/5 签名 + 打包 =="
# 默认 entitlements 为空（不含 App Groups），避免免费重签冲突导致白屏/黑屏；
# 需要 worse_query 的高级签名可用 ZB_ENTITLEMENTS 指向自己的 entitlements。
ENTITLEMENTS="${ZB_ENTITLEMENTS:-Resources/ZhiBanGlass.entitlements}"
if [ ! -f "$ENTITLEMENTS" ]; then echo "entitlements not found: $ENTITLEMENTS" >&2; exit 1; fi
codesign -f -s - --entitlements "$ENTITLEMENTS" "$APP"
codesign -dv "$APP" 2>&1 | head -5 || true
rm -f "$OUT"
(cd "$BUILD" && zip -qry "$OUT" "Payload")
echo "IPA: $OUT"
ls -lh "$OUT"
