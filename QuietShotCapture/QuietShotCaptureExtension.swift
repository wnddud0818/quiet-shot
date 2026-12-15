import AVKit
import ExtensionKit
import LockedCameraCapture
import SwiftUI

/// 잠금 화면 캡처 확장. 기기가 잠긴 상태에서 카메라 제어 버튼(iPhone 16 이상)·잠금 화면·제어 센터·동작 버튼으로
/// QuietShot을 열면 이 확장이 뜬다(잠금 해제 상태면 시스템이 앱을 연다).
///
/// 앱과 같은 카메라 화면(CameraScreen)과 무음 캡처 엔진(CameraController)을 쓴다. 앱 소스는 이 타깃에도
/// 컴파일되며(App/ 폴더 제외), 확장에서 다른 부분은 `CAPTURE_EXTENSION` 조건으로 나눈다.
/// 확장의 제약(Apple LockedCameraCapture 문서)에 맞춘 동작:
/// - 앱의 UserDefaults·App Group을 읽을 수 없다 → 촬영 설정은 `QuietShotCaptureIntent.appContext`로 받는다.
/// - 위치(GPS)는 기록하지 않는다.
/// - 사진 보관함 권한이 있으면 바로 저장하고, 없으면 세션 폴더에 남겼다가 앱이 열릴 때 옮긴다.
/// - 카메라 화면과 `AVCaptureEventInteraction`이 곧바로 떠 있어야 시스템이 확장을 종료하지 않는다.
@main
struct QuietShotCaptureExtension: LockedCameraCaptureExtension {
    init() {
        // AirPods 카메라 제어로 촬영할 때 시스템 셔터 소리를 내지 않음 (앱과 같음)
        if #available(iOS 26.0, *) {
            AVCaptureEventInteraction.defaultCaptureSoundDisabled = true
        }
    }

    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in
            LockedCaptureRoot(session: session)
        }
    }
}

private struct LockedCaptureRoot: View {
    let session: LockedCameraCaptureSession
    @State private var ready = false

    var body: some View {
        ZStack {
            Theme.midnight.ignoresSafeArea()
            if ready {
                CameraScreen()
                    // 확장에서는 scenePhase가 항상 background로 보고되므로 화면이 떠 있는 동안 active로 둔다.
                    .environment(\.scenePhase, .active)
                    .environment(\.openGallery, OpenGalleryAction { openApp() })
            }
        }
        .preferredColorScheme(.dark)
        .task { await prepare() }
    }

    private func prepare() async {
        PhotoLibrarySaver.pendingDirectory = session.sessionContentURL
        // 설정을 받지 못하더라도 카메라는 곧바로 띄운다 (카메라 화면이 늦으면 시스템이 확장을 끝낸다).
        let fallback = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            ready = true
        }
        if let context = try? await QuietShotCaptureIntent.appContext, !ready {
            CaptureLaunchSettings.apply(context)
        }
        fallback.cancel()
        ready = true
    }

    /// 잠금 해제 후 QuietShot 앱을 연다. 앱은 세션 폴더에 남은 촬영본을 사진 보관함으로 옮긴다.
    private func openApp() {
        let activity = NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture)
        Task {
            try? await session.openApplication(for: activity)
        }
    }
}
