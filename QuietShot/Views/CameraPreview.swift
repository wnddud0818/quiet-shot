import AVFoundation
import AVKit
import os
import SwiftUI
import UIKit

/// 볼륨 버튼 / 카메라 제어 버튼 / AirPods 셔터 이벤트 단계
enum HardwareShutterPhase {
    case began
    case ended
    case cancelled
}

/// 본 화면 카메라 미리보기 (프레임을 직접 그리는 FramePreviewView) + 카메라 제스처.
/// - 탭: 초점/노출, 길게 누르기: AE/AF 잠금, 두 손가락 핀치: 줌, 한 손가락 위아래 드래그: 노출
struct CameraPreview: UIViewRepresentable {
    let camera: CameraController
    let source: CameraController.PreviewSource
    let bufferSize: CGSize
    let onTap: (_ devicePoint: CGPoint) -> Void
    let onLongPress: (_ devicePoint: CGPoint) -> Void
    let onPinch: (_ state: UIGestureRecognizer.State, _ scale: CGFloat) -> Void
    let onPan: (_ state: UIGestureRecognizer.State, _ translation: CGSize) -> Void

    func makeUIView(context: Context) -> FramePreviewView {
        let view = FramePreviewView(camera: camera, source: source, mirrored: source.device.position == .front)
        view.onRotationChange = { camera.reportMainPreviewRotation($0, for: source) }
        let coordinator = context.coordinator

        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleTap(_:)))
        let longPress = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.5
        tap.require(toFail: longPress)
        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePinch(_:)))
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        [tap, longPress, pinch, pan].forEach(view.addGestureRecognizer)

        view.bufferSize = bufferSize
        return view
    }

    func updateUIView(_ uiView: FramePreviewView, context: Context) {
        context.coordinator.parent = self
        uiView.bufferSize = bufferSize
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: CameraPreview

        init(parent: CameraPreview) {
            self.parent = parent
        }

        // MARK: 제스처

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view as? FramePreviewView else { return }
            let point = recognizer.location(in: view)
            parent.onTap(view.devicePoint(for: point))
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began, let view = recognizer.view as? FramePreviewView else { return }
            let point = recognizer.location(in: view)
            parent.onLongPress(view.devicePoint(for: point))
        }

        @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            parent.onPinch(recognizer.state, recognizer.scale)
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            let translation = recognizer.translation(in: recognizer.view)
            parent.onPan(recognizer.state, CGSize(width: translation.x, height: translation.y))
        }
    }
}

/// 미리보기가 교체되어도 같은 뷰에서 창 방향과 하드웨어 셔터 입력을 추적한다.
struct CameraWindowObserver: UIViewRepresentable {
    let shutterEnabled: Bool
    let onHardwareShutter: (HardwareShutterPhase) -> Void
    let onForwardFacingCamerasChange: ([String], Bool?) -> Void
    let onInterfaceOrientationChange: (UIInterfaceOrientation) -> Void
    /// UIKit 창 크기 (SwiftUI 루트가 방향 보정으로 돌아가 있어도 실제 창 기준)
    var onWindowSizeChange: (CGSize) -> Void = { _ in }

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        if #available(iOS 17.2, *) {
            let interaction = AVCaptureEventInteraction { [weak view] event in
                switch event.phase {
                case .began: view?.onHardwareShutter?(.began)
                case .ended: view?.onHardwareShutter?(.ended)
                default: view?.onHardwareShutter?(.cancelled)
                }
            }
            view.addInteraction(interaction)
            view.shutterInteraction = interaction
        }
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ view: ObserverView, context: Context) {
        view.onHardwareShutter = onHardwareShutter
        if #available(iOS 17.2, *), let interaction = view.shutterInteraction as? AVCaptureEventInteraction,
           interaction.isEnabled != shutterEnabled {
            interaction.isEnabled = shutterEnabled
        }
        view.onForwardFacingCamerasChange = onForwardFacingCamerasChange
        view.onInterfaceOrientationChange = onInterfaceOrientationChange
        view.onWindowSizeChange = onWindowSizeChange
    }

    final class ObserverView: UIView {
        weak var shutterInteraction: UIInteraction?
        var onHardwareShutter: ((HardwareShutterPhase) -> Void)?
        var onForwardFacingCamerasChange: (([String], Bool?) -> Void)?
        var onInterfaceOrientationChange: ((UIInterfaceOrientation) -> Void)?
        var onWindowSizeChange: ((CGSize) -> Void)?
        private var directionCoordinator: AnyObject?
        private var geometryObservation: NSKeyValueObservation?
        private var lastOrientation: UIInterfaceOrientation = .unknown
        private var lastWindowSize: CGSize?

        /// 창이 붙은 순간·창 크기가 바뀐 순간에 실제 UIWindow 크기를 알린다.
        private func reportWindowSize() {
            guard let size = window?.bounds.size, size.width > 0, size.height > 0, size != lastWindowSize else { return }
            lastWindowSize = size
            OrientationLog.event("window size=\(size) "
                                 + "interface=\(window?.windowScene?.effectiveGeometry.interfaceOrientation.rawValue ?? 0)")
            // 레이아웃 도중 SwiftUI 상태를 바꾸지 않도록 다음 런루프에서 알린다.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lastWindowSize == size else { return }
                self.onWindowSizeChange?(size)
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            reportWindowSize()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            geometryObservation?.invalidate()
            directionCoordinator = nil
            lastOrientation = .unknown
            lastWindowSize = nil
            reportWindowSize()
            guard let scene = window?.windowScene else { return }
            directionCoordinator = DuoSupport.makeDirectionCoordinator(view: self) { [weak self, weak scene] ids, outer in
                guard let self, let scene, self.window?.windowScene === scene else { return }
                self.onForwardFacingCamerasChange?(ids, outer)
            }
            geometryObservation = scene.observe(\.effectiveGeometry, options: [.initial, .new]) { [weak self] scene, _ in
                DispatchQueue.main.async {
                    guard let self, self.window?.windowScene === scene else { return }
                    let orientation = scene.effectiveGeometry.interfaceOrientation
                    OrientationLog.event("effectiveGeometry interface=\(orientation.rawValue) "
                                         + "window=\(String(describing: self.window?.bounds.size))")
                    self.reportWindowSize()
                    guard orientation != .unknown, orientation != self.lastOrientation else { return }
                    self.lastOrientation = orientation
                    self.onInterfaceOrientationChange?(orientation)
                }
            }
        }
    }
}

/// 창 회전 전환을 관측해 바뀐 인터페이스 방향을 전환과 같은 순간에 알린다.
/// 지원 방향은 Info.plist의 정적 선언(세로)만 쓰고 런타임에 바꾸지 않는다.
/// iPhone Duo 안쪽 화면은 그 선언과 관계없이 창을 받으며(UIRequiresFullScreen = NO),
/// 버튼·미리보기·라벨은 그 창 좌표 한 벌로 배치된다(DuoScreenLayout).
/// 앱 전역 UIView 애니메이션 설정은 건드리지 않는다.
struct RotationTransitionObserver: UIViewControllerRepresentable {
    let onInterfaceOrientationChange: (UIInterfaceOrientation) -> Void

    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onInterfaceOrientationChange = onInterfaceOrientationChange
    }

    final class Controller: UIViewController {
        var onInterfaceOrientationChange: ((UIInterfaceOrientation) -> Void)?

        override func loadView() {
            let view = UIView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            self.view = view
        }

        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            OrientationLog.event("viewWillTransition size=\(size) rotates=\(!coordinator.targetTransform.isIdentity)")
            guard !coordinator.targetTransform.isIdentity else { return }
            // 시스템 회전 애니메이션은 그대로 두고, 바뀐 방향만 전환과 같은 순간에 알린다.
            coordinator.animate(alongsideTransition: { [weak self] _ in
                guard let orientation = self?.view.window?.windowScene?.effectiveGeometry.interfaceOrientation,
                      orientation != .unknown else { return }
                self?.onInterfaceOrientationChange?(orientation)
            }, completion: { [weak self] _ in
                let window = self?.view.window
                OrientationLog.event("transition done window=\(String(describing: window?.bounds.size)) "
                                     + "interface=\(window?.windowScene?.effectiveGeometry.interfaceOrientation.rawValue ?? 0)")
            })
        }
    }
}

/// 방향·화면 상태 관측용 로그 (DEBUG 빌드만, 릴리스에는 코드 자체가 없음).
/// 기본 수준(notice)이라 Xcode 콘솔과 아래 명령에 옵션 없이 보인다. 기하·방향·힌지 값만 기록하고 사용자 정보는 없다.
/// `xcrun simctl spawn booted log stream --style compact --predicate 'subsystem == "QuietShot" AND category == "orientation"'`
enum OrientationLog {
    #if DEBUG
    private static let logger = Logger(subsystem: "QuietShot", category: "orientation")
    #endif

    static func event(_ message: @autoclosure () -> String) {
        #if DEBUG
        let text = message()
        logger.notice("\(text, privacy: .public)")
        #endif
    }
}
