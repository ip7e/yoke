#!/usr/bin/env bash
cd "$(dirname "$0")"
source ./script/setup.sh

./generate.sh

cd xcode
/usr/bin/xcrun xcodebuild build \
    -scheme AeroSpace \
    -configuration Debug \
    -derivedDataPath .xcode-build \
    AEROSPACE_CODE_SIGN_IDENTITY=yoke-codesign

/usr/bin/open .xcode-build/Build/Products/Debug/Yoke-Debug.app
