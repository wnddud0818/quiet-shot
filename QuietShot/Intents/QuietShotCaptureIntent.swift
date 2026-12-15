import AppIntents

/// 카메라 제어 버튼(iPhone 16 이상)·잠금 화면·제어 센터·동작 버튼에서 QuietShot을 여는 시스템 인텐트.
///
/// 시스템이 이 인텐트를 찾을 수 있도록 **앱(QuietShot), 잠금 화면 캡처 확장(QuietShotCapture),
/// 제어 위젯(QuietShotControl) 세 타깃에 모두** 컴파일한다. 이 파일은 다른 앱 코드에 의존하지 않는다.
/// - 기기가 잠금 해제되어 있으면 시스템이 앱을 열고 `perform()`을 실행한다. 앱은 켜지면 바로 카메라 화면이다.
/// - 잠겨 있으면 잠금 화면 위에 캡처 확장이 열린다.
@available(iOS 18.0, *)
struct QuietShotCaptureIntent: CameraCaptureIntent {
    typealias AppContext = CaptureLaunchContext

    static let title: LocalizedStringResource = "QuietShot 무음 카메라 열기"
    static let description = IntentDescription("셔터음 없이 촬영하는 QuietShot 카메라를 엽니다.")

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// 잠금 화면 캡처 확장은 앱의 UserDefaults·App Group을 읽을 수 없다.
/// 그래서 앱이 촬영 설정을 `CameraCaptureIntent.appContext`(최대 4KB)로 넘기고, 확장은 켜질 때 읽어 쓴다.
/// 키는 `SettingsKey` 문자열 그대로이며 값의 종류별로 나눠 담는다 (CaptureLaunchSettings 참고).
struct CaptureLaunchContext: Codable, Sendable, Equatable {
    var bools: [String: Bool] = [:]
    var ints: [String: Int] = [:]
    var strings: [String: String] = [:]
}
