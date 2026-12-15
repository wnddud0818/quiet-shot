import CoreHaptics
import SwiftUI
import UIKit

/// 앱과 잠금 화면 캡처 확장(QuietShotCapture), iPhone과 iPad에서 달라지는 부분.
/// 캡처 확장 타깃은 SWIFT_ACTIVE_COMPILATION_CONDITIONS에 CAPTURE_EXTENSION을 둔다.
enum AppHost {
    #if CAPTURE_EXTENSION
    static let isCaptureExtension = true
    #else
    static let isCaptureExtension = false
    #endif

    /// 진동(햅틱) 하드웨어가 있는지. iPad에는 없으므로 햅틱 설정을 숨긴다.
    static let supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
}

/// 썸네일을 눌렀을 때의 동작.
/// 앱은 사진 앱을 열고, 잠금 화면 캡처 확장은 (Face ID 등으로 잠금 해제 후) QuietShot 앱을 연다.
struct OpenGalleryAction {
    let handler: @MainActor () -> Void

    @MainActor
    func callAsFunction() { handler() }
}

private struct OpenGalleryKey: EnvironmentKey {
    static var defaultValue: OpenGalleryAction {
        OpenGalleryAction {
            #if !CAPTURE_EXTENSION
            if let url = URL(string: "photos-redirect://") {
                UIApplication.shared.open(url)
            }
            #endif
        }
    }
}

extension EnvironmentValues {
    var openGallery: OpenGalleryAction {
        get { self[OpenGalleryKey.self] }
        set { self[OpenGalleryKey.self] = newValue }
    }
}
