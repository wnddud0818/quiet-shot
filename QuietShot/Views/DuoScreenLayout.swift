import SwiftUI

/// iPhone Duo의 화면 상태(닫힘/안쪽 화면, 자세, 글자 회전)를 한 곳에서 정하는 순수 계산.
/// CameraScreen의 배치·글자 각도와 테스트가 모두 같은 값을 읽는다.
/// 지원 인터페이스 방향은 여기서 정하지 않는다(Info.plist 정적 세로 선언 + UIRequiresFullScreen = NO).
///
/// 이벤트가 오는 순서(힌지 최초 통지, 카메라 방향 코디네이터, reserved region, 창 방향)가 실행마다 달라도
/// 같은 입력이면 같은 결과가 나와야 한다. 특히 이미 펼친 채로 앱을 켜서 힌지 통지가 아직 없거나
/// 늦게 오는 경우에도, 이 창에 접는 선(division, 비활성 포함)이 보이면 바로 안쪽 화면으로 판단한다.
struct DuoDisplayState: Equatable {
    struct Inputs: Equatable {
        /// `onHingeChange`의 마지막 값 (nil: 아직 통지 없음 또는 힌지 없는 기기)
        var hingeClosed: Bool?
        /// 카메라 방향 코디네이터가 본 사용자 쪽 전면 카메라 (true: 바깥, false: 안쪽, nil: 모름)
        var outerCameraFacesView: Bool?
        /// 이 창의 reservedRegions(.division, includeInactive)가 하나라도 있음. 안쪽 화면에만 있다.
        var hasDivision = false
        /// 활성 division이 있음 (반접힘)
        var divisionActive = false
        var outerPreviewAvailable = false
        /// horizontal·vertical size class가 모두 regular
        var regularSizeClasses = false
        /// 창(scene)이 가로로 긴지
        var windowLandscape = false
        /// UIKit 창(UIWindow.bounds)의 크기. 창과 인터페이스 방향이 어긋난 호환 상태에서는 SwiftUI 루트가
        /// 세로로 그려진 뒤 통째로 돌려 표시될 수 있으므로(v3 cold launch 증거), SwiftUI 크기 대신 이 값을 쓴다.
        var windowSize: CGSize? = nil
    }

    /// 가로·세로 두 축이 모두 이 폭 이상인 창은 iPhone 한 화면(일반 iPhone 가로 874×402, Duo 바깥 678×466)에는
    /// 나올 수 없는 넓은 장면이다. 기종 식별이 아니라 지금 받은 창의 기하로 판단한다.
    /// iPad 전체 화면·큰 Split View 창(예: 1180×820, 678×1032)도 여기에 해당해 안쪽 화면과 같은 넓은 배치를 쓰고,
    /// 좁은 Split View·Slide Over 창은 일반 iPhone 배치를 쓴다 (tests/DuoInnerWideLayoutTests.swift [IPAD]).
    static let minimumWideSceneSide: CGFloat = 600

    /// 두 축 모두 넓은 창인지 (방향과 무관: 951×669와 회전 중 669×951 모두 해당)
    static func isWideScene(_ size: CGSize?) -> Bool {
        guard let size else { return false }
        return min(size.width, size.height) >= minimumWideSceneSide
    }

    /// 닫힌 바깥 화면인지 판단한 값 (nil: 판단할 근거 없음 → 일반 iPhone 규칙)
    let hingeClosed: Bool?
    let closed: Bool
    /// 안쪽 화면(또는 그에 준하는 넓은 화면)
    let inner: Bool
    /// Duo 전용 배치(DuoControlSpace 기반)를 쓰는지
    let fixedControls: Bool
    let posture: DuoControlSpace.Posture
    /// 버튼을 기기에 고정하고 글자만 돌리는지 (닫힌 바깥 화면만)
    let rotatesGlyphs: Bool

    init(_ input: Inputs) {
        // 지금 받은 창의 기하가 힌지·카메라 통지보다 우선한다.
        // - division은 안쪽 화면에만 있다.
        // - 두 축이 모두 넓은 창은 닫힌 바깥 화면이나 일반 iPhone에서 나올 수 없다.
        // cold launch에서 힌지 최초값이 없거나 늦거나 닫힘으로 와도(stale), 같은 창이면 같은 판단이 된다.
        // 안쪽 화면 Split View처럼 좁은 창은 division·힌지로 판단한다.
        let wide = Self.isWideScene(input.windowSize)
        let resolved: Bool? = (input.hasDivision || wide) ? false : (input.hingeClosed ?? input.outerCameraFacesView)
        hingeClosed = resolved
        closed = resolved == true
        inner = resolved == false || input.hasDivision || input.outerPreviewAvailable || input.regularSizeClasses
        fixedControls = resolved != nil || input.hasDivision || input.outerPreviewAvailable
        if fixedControls {
            posture = closed ? .closed : (input.divisionActive ? .folded : .open)
        } else {
            let landscape = input.windowSize.map { $0.width > $0.height } ?? input.windowLandscape
            posture = (landscape || inner) ? .open : .closed
        }
        rotatesGlyphs = fixedControls && closed
    }
}

/// iPhone Duo 화면에서 미리보기 사각형과 조작부 배치 방식을 정하는 순수 계산.
/// CameraScreen과 tests/DuoInnerWideLayoutTests.swift가 같은 함수를 쓴다.
///
/// 안쪽 화면(펼침·반접힘)은 창 좌표 한 벌로 위치·탭·라벨을 정의한다(`sceneDegrees` = 0).
/// 기기 기준 좌표로 돌려 그리는 방식은 닫힌 바깥 화면에만 남는다.
struct DuoScreenLayout: Equatable {
    enum Style: Equatable {
        /// 미리보기 위에 조작부를 얹는 기존 배치. 넓은 배치를 둘 폭이 없을 때의 fallback.
        case overlay
        /// 넓은 창: 가운데 미리보기, 왼쪽 빠른 옵션 열, 오른쪽 셔터 열.
        case columns
        /// 활성 접는 선이 이 창을 나눔: 미리보기 패널과 조작 패널.
        case split
    }

    /// 넓은 배치에서 미리보기가 fallback 미리보기 폭의 이 비율보다 작아지면 fallback을 쓴다.
    static let minimumColumnsShare: CGFloat = 0.6
    /// 넓은 배치 미리보기의 최소 폭(pt)
    static let minimumColumnsPreviewWidth: CGFloat = 320

    let style: Style
    /// 창(scene) 좌표의 미리보기. 선택한 비율 그대로다.
    let preview: CGRect
    /// 미리보기가 가로인지 (기존 계약: 미리보기 영역의 모양을 따른다. 정사각형 센서 출력 비율에도 쓰인다)
    let previewLandscape: Bool
    /// DuoCaptureControls가 controlsBleed 가장자리에서 피해야 하는 거리 (세로 막대·홈 인디케이터·카메라 구멍)
    let safeArea: EdgeInsets

    /// 안쪽 화면은 인터페이스 방향과 관계없이 창 좌표를 쓴다. 닫힌 바깥 화면만 기존처럼 방향을 반영한다.
    /// 회전 중 창 크기와 방향 값이 어긋난 프레임이 있어도 안쪽 화면 배치에는 방향 값이 들어가지 않는다.
    static func sceneDegrees(closed: Bool, interfaceDegrees: Double) -> Double {
        closed ? interfaceDegrees : 0
    }

    /// - portraitAspect: 세로 미리보기의 가로÷세로 (예: 4:3 → 0.75). 가로 미리보기면 역수를 쓴다.
    /// - occlusion: 조작 영역(`space.controls`) 기준 카메라 구멍 여백
    init(space: DuoControlSpace, portraitAspect: CGFloat, railWidth: CGFloat, occlusion: EdgeInsets = EdgeInsets()) {
        let controls = space.controls
        let bleed = space.controlsBleed
        let insets = EdgeInsets(top: controls.minY - bleed.minY + occlusion.top,
                                leading: controls.minX - bleed.minX + occlusion.leading,
                                bottom: bleed.maxY - controls.maxY + occlusion.bottom,
                                trailing: bleed.maxX - controls.maxX + occlusion.trailing)
        safeArea = insets
        let pane = space.viewfinder.applying(space.fixedToScene)
        let landscape = pane.width > pane.height
        previewLandscape = landscape
        let aspect = landscape ? 1 / portraitAspect : portraitAspect

        if space.split {
            style = .split
            preview = Self.fit(pane, aspect: aspect)
            return
        }

        // 기존 배치: 전체 화면 미리보기에서 셔터 열에 남는 폭만 양보한다.
        var image = CGRect(origin: .zero, size: space.size)
        if space.sideRail {
            let fixedAspect = abs(space.sceneDegrees) == 90 ? 1 / aspect : aspect
            image.size.width -= FramePreviewMath.trailingPadding(
                viewport: image.size, aspect: fixedAspect, railWidth: railWidth, safeAreaInset: insets.trailing
            )
        }
        let overlay = Self.fit(image.applying(space.fixedToScene), aspect: aspect)

        // 넓은 창: 양옆 열(레일 폭 + 안전 여백)을 비우고 가운데에 같은 비율로 가장 크게.
        let scene = CGRect(origin: .zero, size: space.sceneSize)
        let margin = max(insets.leading, insets.trailing) + railWidth
        if space.sceneDegrees == 0, space.sideRail, scene.width > scene.height, scene.width > margin * 2 {
            let centered = Self.fit(scene.insetBy(dx: margin, dy: 0), aspect: aspect)
            if centered.width >= max(Self.minimumColumnsPreviewWidth, overlay.width * Self.minimumColumnsShare) {
                style = .columns
                preview = centered
                return
            }
        }
        style = .overlay
        preview = overlay
    }

    /// SwiftUI `.aspectRatio(aspect, contentMode: .fit)`과 같은 가운데 맞춤
    static func fit(_ rect: CGRect, aspect: CGFloat) -> CGRect {
        guard rect.width > 0, rect.height > 0, aspect > 0 else { return CGRect(x: rect.midX, y: rect.midY, width: 0, height: 0) }
        let width = min(rect.width, rect.height * aspect)
        let height = width / aspect
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }
}
