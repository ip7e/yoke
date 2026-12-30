#!/usr/bin/env bash
cd "$(dirname "$0")"
source ./script/setup.sh

build_version="0.0.0-SNAPSHOT"
codesign_identity="yoke-codesign"
while test $# -gt 0; do
    case $1 in
        --build-version) build_version="$2"; shift 2;;
        --codesign-identity) codesign_identity="$2"; shift 2;;
        *) echo "Unknown option $1" > /dev/stderr; exit 1 ;;
    esac
done

source ./versions.sh
export SWIFTPM_MACOS_MIN_DEPLOYMENT_TARGET=$MACOS_MIN_DEPLOYMENT_TARGET
export SWIFTPM_WARNINGS_AS_ERRORS=1

#############
### BUILD ###
#############

./generate.sh

build_info_file="$PWD/.build-info.txt"
printf '%s\n%s\n%s\n' "$build_version" "$(git rev-parse HEAD)" "$(git rev-parse --short HEAD)" > "$build_info_file"

rm -rf .release && mkdir .release

app_log=$PWD/.release/build-app.log
echo "$app_log"
./script/build-release-app.sh \
    --app-name Yoke \
    --build-info-file "$build_info_file" \
    --build-version "$build_version" \
    --codesign-identity "$codesign_identity" > "$app_log" 2>&1

################
### VALIDATE ###
################

expected_layout=$(cat <<EOF
.release/Yoke.app
.release/Yoke.app/Contents
.release/Yoke.app/Contents/_CodeSignature
.release/Yoke.app/Contents/_CodeSignature/CodeResources
.release/Yoke.app/Contents/MacOS
.release/Yoke.app/Contents/MacOS/Yoke
.release/Yoke.app/Contents/Resources
.release/Yoke.app/Contents/Resources/default-config.toml
.release/Yoke.app/Contents/Resources/AppIcon.icns
.release/Yoke.app/Contents/Resources/Assets.car
.release/Yoke.app/Contents/Frameworks
.release/Yoke.app/Contents/Frameworks/libswiftCompatibilitySpan.dylib
.release/Yoke.app/Contents/Info.plist
.release/Yoke.app/Contents/PkgInfo
EOF
)

if test "$expected_layout" != "$(find .release/Yoke.app)"; then
    echo "!!! Expected/Actual layout don't match !!!"
    find .release/Yoke.app
    exit 1
fi

codesign -v .release/Yoke.app

############
### PACK ###
############

cd .release
    mkdir -p "Yoke-v$build_version"
    cp -r Yoke.app "Yoke-v$build_version"
    zip -r "Yoke-v$build_version.zip" "Yoke-v$build_version"
cd -

echo ""
echo "=== Built Yoke-v$build_version.zip ==="
echo "SHA-256: $(shasum -a 256 .release/Yoke-v$build_version.zip | awk '{print $1}')"
