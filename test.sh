#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
xcrun swiftc -module-cache-path /private/tmp/g700-receiver-build-cache Sources/Profile.swift Sources/Actions.swift Tests/ProfileTests.swift -o /private/tmp/g700-macos-profile-tests
/private/tmp/g700-macos-profile-tests
