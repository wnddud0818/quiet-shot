import AVKit
import SwiftUI

@main
struct QuietShotApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // AirPods 카메라 제어(줄기 클릭)로 촬영할 때 시스템 셔터 소리를 내지 않음
        if #available(iOS 26.0, *) {
            AVCaptureEventInteraction.defaultCaptureSoundDisabled = true
        }
        // 잠금 화면 캡처 확장이 남긴 촬영본을 사진 보관함으로 옮기고, 확장이 쓸 촬영 설정을 올린다.
        LockedCaptureImporter.start()
        CaptureLaunchSettings.publish()
    }

    var body: some Scene {
        WindowGroup {
            CameraScreen()
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, phase in
            // 카메라 제어 버튼으로 잠금 화면에서 열기 전에 앱을 떠나므로, 떠날 때의 설정을 확장에 넘긴다.
            if phase != .active { CaptureLaunchSettings.publish() }
        }
    }
}
