import AppIntents
import SwiftUI
import WidgetKit

/// 제어 위젯 확장. 시스템은 이 제어(QuietShotCaptureIntent)와 잠금 화면 캡처 확장이 함께 있어야
/// QuietShot을 카메라 제어 버튼(설정 > 카메라 > 카메라 제어 > 카메라 실행)·잠금 화면·제어 센터·동작 버튼에 띄운다.
@main
struct QuietShotControlBundle: WidgetBundle {
    var body: some Widget {
        QuietShotLaunchControl()
    }
}

struct QuietShotLaunchControl: ControlWidget {
    static let kind = "com.wnddud0818.QuietShot.launch"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: QuietShotCaptureIntent()) {
                Label("QuietShot", systemImage: "camera.shutter.button")
            }
        }
        .displayName("QuietShot 무음 카메라")
        .description("잠금 화면에서도 셔터음 없이 바로 촬영합니다.")
    }
}
