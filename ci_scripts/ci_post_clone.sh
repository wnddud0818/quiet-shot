#!/bin/bash
set -euo pipefail
cd "${CI_PRIMARY_REPOSITORY_PATH:?}"
# QuietShot uses standalone Swift checks, not XCTest targets.
[[ "${CI_WORKFLOW:?}" == Default ]] || exit 0
out=$(mktemp -d "${TMPDIR:?}/quiet-checks.XXXXXX")
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
unset MACOSX_DEPLOYMENT_TARGET
views=QuietShot/Views
xcrun --sdk macosx swiftc "$views/FramePreviewMath.swift" tests/PreviewGeometryTests.swift -o "$out/preview"
"$out/preview"
controls=("$views/DuoCaptureControls.swift" "$views/DuoControlSpace.swift")
xcrun --sdk macosx swiftc "${controls[@]}" tests/DuoCaptureControlsTests.swift -o "$out/controls"
"$out/controls"
xcrun --sdk macosx swiftc "${controls[@]}" "$views/DuoScreenLayout.swift" "$views/FramePreviewMath.swift" tests/DuoInnerWideLayoutTests.swift -o "$out/layout"
"$out/layout"
xcrun --sdk macosx swiftc QuietShot/App/LockedCaptureImporter.swift tests/LockedCaptureImportTests.swift -o "$out/import"
"$out/import"
echo 'QuietShot: 4 host checks passed'
