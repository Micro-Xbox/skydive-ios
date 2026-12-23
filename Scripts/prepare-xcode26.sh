#!/bin/bash
# Apply only to a disposable CI checkout after bootstrap verified pinned sources.
set -euo pipefail
xcodebuild -version | grep '^Xcode 26\.'
swift --version | grep -E 'Swift version 6\.[3-9]'
sed -i '' 's/27\.0/26.0/g' project.yml Runtime/Package.swift
sed -i '' -e 's/swift-tools-version: 6.4/swift-tools-version: 6.3/' \
  -e 's/\.iOS(\.v27)/.iOS(.v26)/' .build/devicehub/Packages/DeviceHubKit/Package.swift
sed -i '' -e 's/Xcode 27/Xcode 26/g' -e 's/DEPLOYMENT_TARGET="27.0"/DEPLOYMENT_TARGET="26.0"/' \
  .build/devicehub/Scripts/build-protocol-xcframework.sh
sed -i '' -e 's/EXPECTED_MINIMUM="27.0"/EXPECTED_MINIMUM="26.0"/' \
  -e 's/iOS 27/iOS 26/g' -e 's/Simulator 27/Simulator 26/g' \
  .build/devicehub/Scripts/verify-protocol-xcframework.sh
