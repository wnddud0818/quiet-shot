import Foundation

/// 앱의 촬영 설정을 잠금 화면 캡처 확장에 넘기는 통로 (`QuietShotCaptureIntent.appContext`).
///
/// - 앱: 실행할 때와 화면을 떠날 때(비활성·백그라운드) 현재 설정을 올린다. 잠금 화면에서 카메라 제어 버튼을
///   누르려면 앱을 먼저 떠나야 하므로 마지막으로 바꾼 설정까지 전달된다.
/// - 캡처 확장: 켜질 때 받아 자기 UserDefaults에 적어 두고, 화면은 평소처럼 @AppStorage로 읽는다.
///   확장의 저장소는 확장이 끝나면 지워지므로 잠금 화면에서 바꾼 설정은 그 실행에만 쓰인다.
///
/// 위치(GPS)는 확장에서 쓰지 않으므로 넘기지 않는다.
enum CaptureLaunchSettings {
    static let boolKeys = [
        SettingsKey.mirrorFrontCamera, SettingsKey.showGrid, SettingsKey.hapticOnCapture,
        SettingsKey.zoomDialHaptics, SettingsKey.forceFrameEngine, SettingsKey.movieMicrophone,
        SettingsKey.frontWideFraming,
    ]
    static let intKeys = [SettingsKey.captureTimer]
    static let stringKeys = [SettingsKey.saveFormat, SettingsKey.aspectRatio, SettingsKey.movieQuality]

    /// 설정한 적 있는 값만 담는다 (기본값은 양쪽 코드의 기본값을 그대로 쓴다)
    static func snapshot(of defaults: UserDefaults = .standard) -> CaptureLaunchContext {
        var context = CaptureLaunchContext()
        for key in boolKeys {
            if let value = defaults.object(forKey: key) as? Bool { context.bools[key] = value }
        }
        for key in intKeys where defaults.object(forKey: key) != nil {
            context.ints[key] = defaults.integer(forKey: key)
        }
        for key in stringKeys {
            if let value = defaults.string(forKey: key) { context.strings[key] = value }
        }
        return context
    }

    static func apply(_ context: CaptureLaunchContext, to defaults: UserDefaults = .standard) {
        for key in boolKeys {
            if let value = context.bools[key] { defaults.set(value, forKey: key) }
        }
        for key in intKeys {
            if let value = context.ints[key] { defaults.set(value, forKey: key) }
        }
        for key in stringKeys {
            if let value = context.strings[key] { defaults.set(value, forKey: key) }
        }
    }

    #if !CAPTURE_EXTENSION
    /// 메인 스레드 전용: 마지막으로 올린 값 (같은 값을 반복해서 올리지 않음, 실패하면 다음에 다시 올림)
    private static var lastPublished: CaptureLaunchContext?

    /// 앱의 현재 설정을 시스템에 올린다 (메인 스레드). iOS 17에서는 아무것도 하지 않는다.
    static func publish() {
        guard #available(iOS 18.0, *) else { return }
        let context = snapshot()
        guard context != lastPublished else { return }
        Task { @MainActor in
            do {
                try await QuietShotCaptureIntent.updateAppContext(context)
                lastPublished = context
            } catch {
                // 다음 화면 전환 때 다시 올린다.
            }
        }
    }
    #endif
}
