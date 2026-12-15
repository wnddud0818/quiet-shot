import AVFoundation
import SwiftUI
import UIKit

struct CameraScreen: View {
    var body: some View {
        GeometryReader { geometry in
            CameraContent(size: geometry.size, regions: DuoRegions.read(geometry),
                          safeInsets: geometry.safeAreaInsets)
        }
    }
}

private struct CameraContent: View {
    let size: CGSize
    let regions: DuoRegions
    let safeInsets: EdgeInsets
    @StateObject private var camera = CameraController()
    @StateObject private var orientation = DeviceOrientationMonitor()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openGallery) private var openGallery
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @AppStorage(SettingsKey.showGrid) private var showGrid = false
    @AppStorage(SettingsKey.saveLocation) private var saveLocation = true
    @AppStorage(SettingsKey.aspectRatio) private var aspectRatio: AspectRatioOption = .fourThree
    @AppStorage(SettingsKey.captureTimer) private var captureTimer: CaptureTimer = .off
    @AppStorage(SettingsKey.saveFormat) private var saveFormat: SaveFormat = .heic

    @State private var showSettings = false

    @State private var focus: FocusMark?
    @State private var focusDimmed = false
    @State private var focusTask: Task<Void, Never>?
    @State private var exposureDragStart: Float?
    @State private var pinchStartFactor: CGFloat?

    @State private var flashOpacity: Double = 0
    @State private var flipButtonAngle: Double = 0
    @State private var thumbnailScale: CGFloat = 1
    @State private var countdownTask: Task<Void, Never>?
    @State private var hardwareHoldTask: Task<Void, Never>?
    @State private var hardwareBurst = false
    @State private var hardwarePressMode: CameraController.CaptureMode?
    @State private var interfaceOrientation: UIInterfaceOrientation = .unknown
    /// 실제 UIWindow 크기 (SwiftUI 루트가 방향 보정으로 돌아가 있을 때도 창 기준)
    @State private var windowSize: CGSize?

    // iPhone Duo
    @State private var hingeReading: Bool?
    @State private var controlAnchor: DuoControlSpace.Anchor?
    @State private var outerCameraFacesView: Bool?
    @State private var showDuoSettings = false
    /// 커버 화면 미리보기는 펼친 상태에서 버튼을 눌러야 켜진다 (접으면 다시 꺼짐)
    @State private var outerPreviewEnabled = false
    @State private var outerPreviewAvailable = false

    init(size: CGSize, regions: DuoRegions, safeInsets: EdgeInsets) {
        self.size = size
        self.regions = regions
        self.safeInsets = safeInsets
    }

    /// 셀프 타이머 남은 초 (바깥 화면과 공유)
    private var countdown: Int? { camera.countdown }

    /// 화면 상태는 한 곳(DuoDisplayState)에서만 정한다. 배치·글자 각도가 모두 이 값을 읽어
    /// 힌지·카메라·영역·창 방향 통지의 도착 순서가 달라도 같은 입력이면 같은 화면이 된다.
    private var displayState: DuoDisplayState {
        DuoDisplayState(.init(
            hingeClosed: hingeReading, outerCameraFacesView: outerCameraFacesView,
            hasDivision: regions.hasDivision, divisionActive: regions.divisionActive,
            outerPreviewAvailable: outerPreviewAvailable,
            regularSizeClasses: horizontalSizeClass == .regular && verticalSizeClass == .regular,
            windowLandscape: sceneSize.width > sceneSize.height,
            windowSize: windowSize
        ))
    }
    private var hingeClosed: Bool? { displayState.hingeClosed }
    private var duoClosed: Bool { displayState.closed }
    private var innerDisplay: Bool { displayState.inner }
    private var landscape: Bool { size.width > size.height }
    private var hardwareShutterEnabled: Bool {
        scenePhase == .active && camera.status == .running && camera.previewSource != nil
            && !showSettings && !showDuoSettings && !camera.isChangingMode && !camera.isSwitchingCamera
    }

    var body: some View {
        ZStack {
            Theme.midnight.ignoresSafeArea()
            switch camera.status {
            case .idle:
                ProgressView().tint(.white)
            case .unauthorized:
                PermissionView()
            case .unavailable(let message):
                UnavailableView(message: message)
            case .running:
                runningContent
            }
        }
        .overlay(alignment: .top) { toastView }
        .background {
            CameraWindowObserver(
                shutterEnabled: hardwareShutterEnabled,
                onHardwareShutter: handleHardwareShutter,
                onForwardFacingCamerasChange: { ids, outer in
                    outerCameraFacesView = outer
                    camera.updateForwardFacingCameras(ids)
                },
                onInterfaceOrientationChange: { interfaceOrientation = $0 },
                onWindowSizeChange: { windowSize = $0 }
            )
        }
        .background {
            // 지원 방향은 Info.plist 정적 선언만 쓴다. 여기서는 창 회전 전환을 관측해 방향만 전달한다.
            RotationTransitionObserver(onInterfaceOrientationChange: { interfaceOrientation = $0 })
        }
        .modifier(DuoHingeObserver(isClosed: $hingeReading))
        .onChange(of: displayState, initial: true) { _, state in
            OrientationLog.event("Current state hinge=\(String(describing: hingeReading)) "
                                 + "outerCamera=\(String(describing: outerCameraFacesView)) "
                                 + "division=\(regions.hasDivision)/\(regions.divisionActive) "
                                 + "window=\(String(describing: windowSize)) swiftUI=\(sceneSize) "
                                 + "sizeClass=\(String(describing: horizontalSizeClass))/\(String(describing: verticalSizeClass)) "
                                 + "interface=\(interfaceOrientation.rawValue) "
                                 + "device=\(orientation.iconRotation) → closed=\(state.closed) inner=\(state.inner) "
                                 + "posture=\(state.posture) fixed=\(state.fixedControls) "
                                 + "rotatesGlyphs=\(state.rotatesGlyphs)")
        }
        .onChange(of: hingeClosed) { _, closed in
            showSettings = false
            showDuoSettings = false
            if closed == true { outerPreviewEnabled = false }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            camera.start()
            orientation.start()
            updateLocationUpdates()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                camera.start()
            } else {
                camera.stopBurst()
                cancelCountdown()
                cancelHardwareHold()
                if phase == .background { camera.stopRecording() }
            }
            updateLocationUpdates()
        }
        .onChange(of: camera.status) { _, _ in updateLocationUpdates() }
        .onChange(of: hardwareShutterEnabled) { _, enabled in
            if !enabled { cancelHardwareHold() }
        }
        .onChange(of: camera.previewSource?.id) {
            cancelHardwareHold()
            focusTask?.cancel()
            focus = nil
        }
        .onDisappear { cancelHardwareHold() }
        .onChange(of: saveLocation) { _, _ in updateLocationUpdates() }
        .onChange(of: orientation.iconRotation) { _, rotation in
            camera.deviceIsLandscape = abs(rotation) == 90
        }
        .onChange(of: camera.isFocusLocked) { _, locked in
            if !locked, focus?.locked == true { focus = nil }
        }
        .onChange(of: camera.thumbnail) { _, _ in popThumbnail() }
        .onChange(of: camera.cameraLabel) { _, label in
            if label.contains("화면") { camera.toast = label }   // iPhone Duo 전면 카메라 전환 안내
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(camera: camera)
                .preferredColorScheme(.dark)
        }
    }

    // MARK: - 레이아웃

    /// 세로: 상단 바 / 미리보기 / 하단 셔터 바
    private var portraitLayout: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 16)
                .frame(height: 52)
            previewArea(landscape: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            bottomControls(vertical: false)
                .padding(.horizontal, 28)
                .padding(.top, 10)
                .padding(.bottom, 14)
        }
    }

    /// 가로(iPhone Duo 안쪽 화면 등): 왼쪽 도구 / 미리보기 / 오른쪽 셔터 열
    private var landscapeLayout: some View {
        HStack(spacing: 0) {
            VStack(spacing: 18) {
                torchButton
                Spacer()
                statusPill(vertical: true)
                Spacer()
                CircleIconButton(systemName: "gearshape.fill", action: openSettings)
                    .rotationEffect(iconAngle)
            }
            .padding(.vertical, 20)
            .frame(width: 76)
            previewArea(landscape: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            bottomControls(vertical: true)
                .padding(.vertical, 24)
                .frame(width: 120)
        }
    }

    // MARK: - iPhone Duo 레이아웃

    private var usesFixedControls: Bool { displayState.fixedControls }

    private var sceneAngle: Double { Self.angle(for: interfaceOrientation) }

    private var safeBounds: CGRect {
        CGRect(origin: CGPoint(x: safeInsets.leading, y: safeInsets.top), size: size)
    }

    private var sceneSize: CGSize {
        CGSize(width: size.width + safeInsets.leading + safeInsets.trailing,
               height: size.height + safeInsets.top + safeInsets.bottom)
    }

    private var controlSpace: DuoControlSpace {
        let state = displayState
        let fixed = state.fixedControls
        // 안쪽 화면은 창 좌표 한 벌로 배치한다. 닫힌 바깥 화면만 인터페이스 방향을 반영한다.
        let degrees = fixed ? DuoScreenLayout.sceneDegrees(closed: state.closed, interfaceDegrees: sceneAngle) : 0
        return DuoControlSpace(sceneSize: sceneSize, safeBounds: safeBounds, sceneDegrees: degrees,
                               posture: state.posture,
                               sceneFold: regions.fold?.offsetBy(dx: safeBounds.minX, dy: safeBounds.minY),
                               previous: fixed ? controlAnchor : nil)
    }

    private static let railWidth: CGFloat = 96

    /// 카메라 구멍 영역을 기기 기준 좌표(DuoControlSpace)로 옮긴 것
    private func fixedRegions(_ space: DuoControlSpace) -> DuoRegions {
        let inverse = space.fixedToScene.inverted()
        var fixed = regions
        fixed.occlusions = regions.occlusions.map {
            $0.offsetBy(dx: safeBounds.minX, dy: safeBounds.minY).applying(inverse)
        }
        return fixed
    }

    private func screenLayout(_ space: DuoControlSpace) -> DuoScreenLayout {
        DuoScreenLayout(space: space, portraitAspect: previewAspect(landscape: false), railWidth: Self.railWidth,
                        occlusion: fixedRegions(space).occlusionInsets(in: space.controls))
    }

    private var runningContent: some View {
        let space = controlSpace
        let layout = screenLayout(space)
        let previewLandscape = layout.previewLandscape
        return ZStack {
            if usesFixedControls || innerDisplay {
                duoLayout(space: space, layout: layout, previewLandscape: previewLandscape)
                    .position(x: sceneSize.width / 2 - safeBounds.minX, y: sceneSize.height / 2 - safeBounds.minY)
                    .frame(width: size.width, height: size.height)
            } else if landscape {
                landscapeLayout
                    .padding(regions.occlusionInsets(in: size))
            } else {
                portraitLayout
                    .padding(regions.occlusionInsets(in: size))
            }
        }
        .accessibilityHidden(showDuoSettings)
        .overlay(alignment: .trailing) { duoSettingsPanel(space: space) }
        .modifier(OuterDisplayAccessory(camera: camera, isEnabled: $outerPreviewEnabled, isAvailable: $outerPreviewAvailable))
        .onAppear { camera.setInterfaceLandscape(previewLandscape) }
        .onChange(of: previewLandscape) { _, value in camera.setInterfaceLandscape(value) }
        .onChange(of: usesFixedControls && interfaceOrientation != .unknown ? space.anchor : nil, initial: true) {
            _, anchor in controlAnchor = anchor
        }
    }

    private func duoLayout(space: DuoControlSpace, layout: DuoScreenLayout, previewLandscape: Bool) -> some View {
        let bleed = space.controlsBleed
        // 화면 가장자리에서 버튼이 피해야 하는 거리 (세로 막대·홈 인디케이터 + 카메라 구멍).
        // 배경과 아래쪽 촬영 줄은 화면 끝까지 쓰고, 버튼만 이 여백을 지킨다.
        let safeArea = layout.safeArea
        // 미리보기 사각형은 DuoScreenLayout이 창 좌표로 정한다 (테스트와 같은 계산).
        let preview = layout.preview
        let columns = layout.style == .columns
        return ZStack(alignment: .topLeading) {
            // UIView의 레이어와 탭 좌표는 시스템 창과 같은 방향으로 둔다.
            previewArea(landscape: previewLandscape, separateControls: true)
                .frame(width: preview.width, height: preview.height)
                .position(x: preview.midX, y: preview.midY)

            ZStack(alignment: .topLeading) {
                // 반접힘으로 나뉜 창에서는 도구·빠른 옵션·배율까지 모두 조작 패널에 두어 사진을 덮지 않는다.
                DuoCaptureControls(
                    landscape: space.sideRail, railWidth: Self.railWidth, safeArea: safeArea, columns: columns,
                    tools: duoTools,
                    options: quickControls(axis: columns ? .vertical : .horizontal),
                    lenses: zoomControl, modes: modeSelector,
                    shutter: shutter, gallery: galleryControl, flip: flipControl
                )
                .background(alignment: .bottom) {
                    if !columns {
                        LinearGradient(colors: [.clear, Theme.midnight.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                            .frame(height: space.sideRail ? 96 + safeArea.bottom : 184 + safeArea.bottom)
                            .allowsHitTesting(false)
                    }
                }
                .background(alignment: .top) {
                    if layout.style == .overlay {
                        LinearGradient(colors: [Theme.midnight.opacity(0.68), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 140 + safeArea.top).allowsHitTesting(false)
                    }
                }
                .frame(width: bleed.width, height: bleed.height)
                .clipped()
                .position(x: bleed.midX, y: bleed.midY)
            }
            .modifier(DuoControlPlacement(space: space))
            .opacity(camera.isSystemControlFullscreen ? 0 : 1)
        }
        .frame(width: sceneSize.width, height: sceneSize.height)
    }

    private var duoTools: some View {
        HStack(spacing: 6) {
            torchButton
            Spacer(minLength: 0)
            captureStatus
            Spacer(minLength: 0)
            statusPill(vertical: false)
        }
    }

    @ViewBuilder
    private func duoSettingsPanel(space: DuoControlSpace) -> some View {
        if showDuoSettings {
            let pane = space.controls.applying(space.fixedToScene)
                .offsetBy(dx: -safeBounds.minX, dy: -safeBounds.minY)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.45)
                    .onTapGesture { showDuoSettings = false }
                SettingsView(camera: camera, onDone: { showDuoSettings = false })
                    .padding(regions.occlusionInsets(in: pane))
                    .frame(width: min(360, pane.width), height: pane.height)
                    .position(x: pane.maxX - min(360, pane.width) / 2, y: pane.midY)
            }
            .accessibilityAddTraits(.isModal)
        }
    }

    private func openSettings() {
        cancelHardwareHold()
        if usesFixedControls { showDuoSettings = true } else { showSettings = true }
    }

    private var quickControls: some View { quickControls(axis: .horizontal) }

    private func quickControls(axis: Axis) -> some View {
        QuickControls(
            camera: camera,
            aspectRatio: $aspectRatio,
            captureTimer: $captureTimer,
            showGrid: $showGrid,
            saveFormat: $saveFormat,
            iconAngle: iconAngle,
            outerPreview: outerPreviewAvailable ? $outerPreviewEnabled : nil,
            axis: axis,
            onOpenSettings: openSettings
        )
        .id(camera.captureMode)
    }

    /// 닫힌 바깥 화면은 버튼을 기기에 고정하고 글자만 돌린다.
    /// 안쪽 화면은 창 좌표 한 벌로 위치·탭·라벨을 정의하므로 글자를 따로 돌리지 않는다.
    private var rotatesGlyphs: Bool { displayState.rotatesGlyphs }
    /// 미리보기 안의 표시와 고정된 버튼은 서로 다른 좌표계에서 그린다.
    private var previewIconAngle: Angle { .degrees(orientation.iconRotation - sceneAngle) }
    /// 미리보기 위 초점 표시·카운트다운
    private var previewGlyphAngle: Angle {
        if usesFixedControls { return rotatesGlyphs ? previewIconAngle : .zero }
        return iconAngle
    }
    private var iconAngle: Angle {
        if usesFixedControls {
            return rotatesGlyphs ? .degrees(controlSpace.labelDegrees(for: orientation.iconRotation)) : .zero
        }
        return innerDisplay ? .zero : previewIconAngle
    }

    // MARK: - 상단

    private var topBar: some View {
        HStack {
            torchButton
            Spacer()
            statusPill(vertical: false)
            Spacer()
            CircleIconButton(systemName: "gearshape.fill", action: openSettings)
                .rotationEffect(iconAngle)
                .accessibilityLabel("설정")
        }
        .opacity(camera.isSystemControlFullscreen ? 0 : 1)
    }

    @ViewBuilder
    private var torchButton: some View {
        if camera.torchAvailable {
            CircleIconButton(
                systemName: camera.torchOn ? "flashlight.on.fill" : "flashlight.off.fill",
                size: duoClosed ? 44 : 40,
                tint: camera.torchOn ? Theme.midnight : .white,
                background: camera.torchOn ? Theme.accent : Theme.chip
            ) {
                Haptics.selection()
                camera.toggleTorch()
            }
            .rotationEffect(iconAngle)
            .accessibilityLabel(camera.torchOn ? "손전등 끄기" : "손전등 켜기")
        } else {
            Color.clear.frame(width: 40, height: 40)
        }
    }

    /// 무음 표시 + 저장 해상도 (빠른 옵션은 항상 펼쳐져 있으므로 누르는 동작은 없음)
    private func statusPill(vertical: Bool) -> some View {
        let glyphAngle = usesFixedControls ? iconAngle : .zero
        return HStack(spacing: 6) {
            if camera.captureMode == .video {
                Image(systemName: "video.fill")
                    .rotationEffect(glyphAngle)
                Text("동영상")
                    .rotationEffect(glyphAngle)
            } else {
                Image(systemName: "speaker.slash.fill")
                    .rotationEffect(glyphAngle)
                Text(camera.megapixelText(for: aspectRatio)).monospacedDigit().rotationEffect(glyphAngle)
            }
            if camera.captureMode == .photo, captureTimer != .off {
                Image(systemName: "timer")
                    .rotationEffect(glyphAngle)
                Text("\(captureTimer.rawValue)")
                    .monospacedDigit()
                    .rotationEffect(glyphAngle)
            }
        }
        .font(.system(size: 13, weight: .semibold, design: .rounded))
        .frame(minHeight: usesFixedControls ? 32 : nil)
        .foregroundStyle(Color.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(Theme.chip))
        .fixedSize()
        .rotationEffect(vertical ? .degrees(-90) : .zero)
        .frame(width: vertical ? 40 : nil, height: vertical ? 180 : nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(camera.captureMode == .video ? "동영상" : "무음 촬영, \(camera.resolutionText(for: aspectRatio))")
    }

    // MARK: - 미리보기

    private func previewAspect(landscape: Bool) -> CGFloat {
        let frame = camera.previewFrameSize
        let movieAspect = frame.width > 0 && frame.height > 0 ? min(frame.width, frame.height) / max(frame.width, frame.height) : 9.0 / 16.0
        let portraitAspect = camera.captureMode == .video ? movieAspect : aspectRatio.portraitAspect
        return landscape ? 1 / portraitAspect : portraitAspect
    }

    private func previewArea(landscape: Bool, separateControls: Bool = false) -> some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                if let source = camera.previewSource {
                    CameraPreview(
                        camera: camera,
                        source: source,
                        bufferSize: camera.previewFrameSize,
                        onTap: handleTap,
                        onLongPress: handleLongPress,
                        onPinch: handlePinch,
                        onPan: handlePan
                    )
                    .id(source.id)
                    .transition(.identity)
                }
            }
            .overlay {
                if showGrid { GridOverlay().allowsHitTesting(false) }
            }
            .overlay {
                if let focus, let point = focusViewPoint(focus, in: proxy.size) {
                    FocusOverlay(
                        point: point,
                        locked: focus.locked,
                        iconAngle: usesFixedControls ? previewGlyphAngle : .zero,
                        exposureBias: camera.exposureBias,
                        dimmed: focusDimmed,
                        showSlider: exposureDragStart != nil,
                        containerSize: proxy.size
                    )
                    .id(focus.id)
                }
            }
            .overlay {
                // 카메라 전환 중 흐림
                if camera.isSwitchingCamera {
                    Rectangle().fill(.ultraThinMaterial).transition(.opacity)
                }
            }
            .overlay {
                // 카메라가 멈춘 이유 (iPad에서 다른 앱과 함께 띄웠을 때 등)
                if let message = camera.interruptionMessage {
                    interruptionView(message)
                }
            }
            .overlay {
                // 무음이므로 화면 깜빡임으로 촬영 피드백
                Color.black.opacity(flashOpacity).allowsHitTesting(false)
            }
            .overlay { countdownView }
            .overlay(alignment: .top) {
                if !separateControls { topOverlay }
            }
            .overlay(alignment: .bottom) {
                if !separateControls {
                    zoomControl.padding(.horizontal, 24).padding(.bottom, 12)
                }
            }
        }
        .aspectRatio(previewAspect(landscape: landscape), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: landscape ? 18 : 0, style: .continuous))
        .animation(.easeInOut(duration: 0.22), value: aspectRatio)
        .animation(.easeInOut(duration: 0.2), value: camera.isSwitchingCamera)
        .animation(.easeInOut(duration: 0.2), value: camera.interruptionMessage)
        .onChange(of: camera.captureTick) { _, _ in flashCapture() }
    }

    private func interruptionView(_ message: String) -> some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            VStack(spacing: 12) {
                Image(systemName: "video.slash.fill")
                    .font(.system(size: 32))
                Text(message)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.white)
            .padding(24)
            .rotationEffect(previewGlyphAngle)
        }
        .transition(.opacity)
    }

    private var topOverlay: some View {
        VStack(spacing: 8) {
            captureStatus
            quickControls
                .opacity(camera.isSystemControlFullscreen ? 0 : 1)
        }
        .padding(.top, 10)
    }

    private var captureStatus: some View {
        VStack(spacing: 4) {
            if camera.captureMode == .video && (camera.recordingState != .idle || !camera.recordsAudio) {
                recordingBadge
            }
            if camera.isFocusLocked {
                Text("AE/AF 잠금")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.midnight)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Theme.accent))
                    .rotationEffect(usesFixedControls ? iconAngle : .zero)
                    .frame(minHeight: usesFixedControls ? 54 : nil)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: camera.isFocusLocked)
    }

    @ViewBuilder
    private var zoomControl: some View {
        if !camera.isSystemControlFullscreen && countdown == nil {
            ZoomControl(
                configuration: camera.zoom,
                displayZoom: camera.displayZoom,
                iconAngle: iconAngle,
                showsFixedZoom: duoClosed || innerDisplay || regions.fold != nil,
                hapticsEnabled: camera.recordingState == .idle,
                onSelect: { camera.selectZoomPreset($0) },
                onContinuousZoom: { camera.setZoom(display: $0) }
            )
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var countdownView: some View {
        if let countdown {
            Text("\(countdown)")
                .font(.system(size: 120, weight: .thin, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 12)
                .rotationEffect(previewGlyphAngle)
                .contentTransition(.numericText(countsDown: true))
                .animation(.easeOut(duration: 0.25), value: countdown)
                .allowsHitTesting(false)
        }
    }

    // MARK: - 하단

    @ViewBuilder
    private var recordingBadge: some View {
        HStack(spacing: 6) {
            switch camera.recordingState {
            case .starting: Text("녹화 준비 중").rotationEffect(usesFixedControls ? iconAngle : .zero)
            case .recording(let start):
                Circle().fill(.red).frame(width: 9, height: 9)
                Text(start, style: .timer).fixedSize()
                    .rotationEffect(usesFixedControls ? iconAngle : .zero)
                    .accessibilityLabel("녹화 시간")
            case .finishing: Text("저장 중").rotationEffect(usesFixedControls ? iconAngle : .zero)
            case .idle: EmptyView()
            }
            if !camera.recordsAudio {
                Label("소리 없음", systemImage: "mic.slash.fill")
                    .rotationEffect(usesFixedControls ? iconAngle : .zero)
            }
        }
        .font(.caption.bold().monospacedDigit())
        .frame(minHeight: usesFixedControls ? 60 : nil)
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Theme.glass))
    }

    private var modeSelector: some View {
        HStack(spacing: 0) {
            modeButton(.photo, label: "사진")
            modeButton(.video, label: "동영상")
        }
        .background(Capsule().fill(Theme.chip))
        .disabled(camera.recordingState != .idle || camera.isChangingMode || camera.isSwitchingCamera || camera.isBursting || countdown != nil)
    }

    private func modeButton(_ mode: CameraController.CaptureMode, label: String) -> some View {
        let selected = camera.captureMode == mode
        return Button {
            cancelHardwareHold()
            camera.setCaptureMode(mode)
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .fixedSize()
                .rotationEffect(iconAngle)
                .frame(width: 46, height: 44)
                .foregroundStyle(selected ? Theme.midnight : .white)
                .background(Capsule().fill(selected ? Theme.accent : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var shutter: some View {
        if camera.captureMode == .video {
            Button(action: shutterTapped) {
                ZStack {
                    Circle().strokeBorder(.white, lineWidth: 4)
                    if camera.recordingState == .idle {
                        Circle().fill(.red).padding(7)
                    } else {
                        RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 30, height: 30)
                    }
                }
                .frame(width: 78, height: 78)
            }
            .buttonStyle(PressableStyle())
            .disabled(camera.recordingState == .finishing || camera.isChangingMode || camera.isSwitchingCamera)
            .accessibilityLabel(camera.recordingState == .idle ? "녹화 시작" : "녹화 정지")
        } else {
            ShutterButton(
                isBursting: camera.isBursting,
                burstCount: camera.burstCount,
                iconAngle: usesFixedControls ? iconAngle : .zero,
                isCountingDown: countdown != nil,
                onTap: shutterTapped,
                onBurstStart: {
                    Haptics.impact()
                    camera.startBurst()
                },
                onBurstEnd: { camera.stopBurst() }
            )
            .disabled(camera.isChangingMode)
        }
    }

    private var galleryControl: some View { thumbnailButton.rotationEffect(iconAngle) }

    private var flipControl: some View {
        CircleIconButton(systemName: "arrow.triangle.2.circlepath", size: 52, action: flipCamera)
            .rotationEffect(.degrees(flipButtonAngle))
            .rotationEffect(iconAngle)
            .accessibilityLabel("전면/후면 전환")
            .disabled(camera.recordingState != .idle || camera.isChangingMode)
    }

    private func bottomControls(vertical: Bool) -> some View {
        Group {
            if vertical {
                VStack {
                    flipControl
                    Spacer(minLength: 0)
                    modeSelector
                    shutter
                    Spacer(minLength: 0)
                    galleryControl
                }
            } else {
                VStack(spacing: 8) {
                    modeSelector
                    HStack {
                        galleryControl
                        Spacer()
                        shutter
                        Spacer()
                        flipControl
                    }
                }
            }
        }
        .opacity(camera.isSystemControlFullscreen ? 0 : 1)
        .animation(.easeOut(duration: 0.2), value: camera.isSystemControlFullscreen)
    }

    private var thumbnailButton: some View {
        Button {
            // 앱: 사진 앱 열기 / 잠금 화면 캡처 확장: 잠금 해제 후 QuietShot 앱 열기
            openGallery()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.chip)
                if let thumbnail = camera.thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.7), lineWidth: 1)
            )
            .scaleEffect(thumbnailScale)
        }
        .buttonStyle(PressableStyle())
        .disabled(camera.recordingState != .idle)
        .accessibilityLabel(AppHost.isCaptureExtension ? "QuietShot 앱 열기" : "사진 앱 열기")
    }

    @ViewBuilder
    private var toastView: some View {
        if let text = camera.toast {
            Text(text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Capsule().fill(Theme.glass))
                .padding(.top, 64)
                .padding(.horizontal, 24)
                .transition(.opacity)
                .task(id: text) {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard !Task.isCancelled else { return }
                    camera.toast = nil
                }
        }
    }

    // MARK: - 제스처 처리

    private func focusViewPoint(_ mark: FocusMark, in size: CGSize) -> CGPoint? {
        guard let source = camera.previewSource, let angle = camera.mainPreviewRotationAngle,
              let transform = FramePreviewMath.deviceToViewTransform(
                viewSize: size, bufferSize: camera.previewFrameSize,
                rotationQuarters: FramePreviewMath.quarterTurns(angle - source.connectionAngle),
                mirrored: source.device.position == .front,
                connectionQuarters: FramePreviewMath.quarterTurns(source.connectionAngle)
              ) else { return nil }
        return mark.devicePoint.applying(transform)
    }

    private func handleTap(_ devicePoint: CGPoint) {
        camera.focus(at: devicePoint, lock: false)
        showFocus(at: devicePoint, locked: false)
    }

    private func handleLongPress(_ devicePoint: CGPoint) {
        Haptics.impact(.medium)
        camera.focus(at: devicePoint, lock: true)
        showFocus(at: devicePoint, locked: true)
    }

    private func handlePinch(_ state: UIGestureRecognizer.State, _ scale: CGFloat) {
        switch state {
        case .began:
            pinchStartFactor = camera.zoomFactor
        case .changed:
            camera.setZoom(factor: (pinchStartFactor ?? camera.zoomFactor) * scale)
        default:
            pinchStartFactor = nil
        }
    }

    /// 초점 표시가 떠 있을 때 위아래로 끌면 노출 보정
    private func handlePan(_ state: UIGestureRecognizer.State, _ translation: CGSize) {
        switch state {
        case .began:
            exposureDragStart = focus != nil ? camera.exposureBias : nil
            if exposureDragStart != nil {
                focusTask?.cancel()
                focusDimmed = false
            }
        case .changed:
            if let start = exposureDragStart {
                camera.setExposureBias(start - Float(translation.height / 110))
            }
        default:
            if exposureDragStart != nil {
                exposureDragStart = nil
                scheduleFocusFade()
            }
        }
    }

    private func showFocus(at devicePoint: CGPoint, locked: Bool) {
        focusDimmed = false
        focus = FocusMark(devicePoint: devicePoint, locked: locked, id: (focus?.id ?? 0) + 1)
        scheduleFocusFade()
    }

    /// 잠시 후 초점 표시를 흐리게(잠금) 또는 숨김(일반)
    private func scheduleFocusFade() {
        focusTask?.cancel()
        let id = focus?.id
        focusTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled, focus?.id == id else { return }
            if focus?.locked == true {
                focusDimmed = true
            } else {
                withAnimation(.easeOut(duration: 0.3)) { focus = nil }
            }
        }
    }

    // MARK: - 셔터 / 타이머 / 하드웨어 버튼

    private func shutterTapped() {
        guard !camera.isChangingMode, !camera.isSwitchingCamera else { return }
        if camera.captureMode == .video {
            if camera.recordingState == .idle { camera.startRecording() } else { camera.stopRecording() }
            return
        }
        if countdownTask != nil {
            cancelCountdown()
            return
        }
        if captureTimer == .off {
            Haptics.impact()
            camera.capture()
        } else {
            startCountdown(seconds: captureTimer.rawValue)
        }
    }

    private func startCountdown(seconds: Int) {
        countdownTask = Task { @MainActor in
            for remaining in stride(from: seconds, through: 1, by: -1) {
                camera.countdown = remaining
                Haptics.selection()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
            }
            camera.countdown = nil
            countdownTask = nil
            Haptics.impact()
            camera.capture()
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        camera.countdown = nil
    }

    /// 볼륨 버튼 / 카메라 제어 버튼: 누르고 떼면 촬영, 길게 누르면 연속 촬영
    private func handleHardwareShutter(_ phase: HardwareShutterPhase) {
        guard hardwareShutterEnabled else {
            cancelHardwareHold()
            return
        }
        switch phase {
        case .began:
            cancelHardwareHold()
            hardwarePressMode = camera.captureMode
            guard camera.captureMode == .photo else { return }
            hardwareHoldTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled, countdown == nil else { return }
                hardwareBurst = true
                Haptics.impact()
                camera.startBurst()
            }
        case .ended:
            let takeShot = hardwarePressMode == camera.captureMode && !hardwareBurst
            cancelHardwareHold()
            if takeShot { shutterTapped() }
        case .cancelled:
            cancelHardwareHold()
        }
    }

    private func cancelHardwareHold() {
        hardwarePressMode = nil
        hardwareHoldTask?.cancel()
        hardwareHoldTask = nil
        if hardwareBurst { camera.stopBurst() }
        hardwareBurst = false
    }

    // MARK: - 애니메이션

    private func flashCapture() {
        flashOpacity = 0.8
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.easeOut(duration: 0.22)) { flashOpacity = 0 }
        }
    }

    private func popThumbnail() {
        thumbnailScale = 0.6
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { thumbnailScale = 1 }
        }
    }

    /// 전환 애니메이션은 버튼에만 적용해 회전 코디네이터의 기준 레이어를 고정한다.
    private func flipCamera() {
        guard !camera.isSwitchingCamera else { return }
        Haptics.selection()
        cancelCountdown()
        focus = nil
        withAnimation(.easeInOut(duration: 0.25)) { flipButtonAngle += 180 }
        camera.switchCamera()
    }

    // MARK: - Helpers

    /// GPS는 카메라가 화면에 떠 있고 위치 기록이 켜져 있을 때만 갱신 (카메라 권한 요청 뒤에 위치 권한 요청)
    /// 잠금 화면 캡처 확장은 위치를 기록하지 않는다.
    private func updateLocationUpdates() {
        guard !AppHost.isCaptureExtension else { return }
        LocationProvider.shared.setEnabled(saveLocation && camera.status == .running && scenePhase == .active)
    }

    /// 인터페이스 방향을 기기 회전각(DeviceOrientationMonitor와 같은 기준)으로 변환
    static func angle(for orientation: UIInterfaceOrientation) -> Double {
        switch orientation {
        case .landscapeRight: return 90
        case .landscapeLeft: return -90
        case .portraitUpsideDown: return 180
        default: return 0
        }
    }
}
