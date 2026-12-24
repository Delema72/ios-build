#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p output
swiftc -swift-version 5 -parse-as-library Sources/VehicleModel.swift Tests/VehicleTests.swift -o output/vehicle-tests
output/vehicle-tests
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
APP="output/Payload/VehicleLab.app"
mkdir -p "$APP"
cp Info.plist "$APP/Info.plist"
plutil -lint "$APP/Info.plist"
xcrun --sdk iphoneos swiftc -swift-version 5 -O -parse-as-library -sdk "$SDK" -target arm64-apple-ios16.0 Sources/VehicleModel.swift Sources/VehicleLabApp.swift -o "$APP/VehicleLab"
xcrun lipo -verify_arch arm64 "$APP/VehicleLab"
xcrun vtool -show-build "$APP/VehicleLab" | tee output/binary-platform.txt
grep -Eq 'platform[[:space:]]+IOS([[:space:]]|$)' output/binary-platform.txt
(cd output && rm -f VehicleLab.ipa && zip -qr VehicleLab.ipa Payload)
unzip -t output/VehicleLab.ipa
