import Foundation
import SwiftUI

/// iPhone Duo 안쪽 화면 넓은 배치 검증.
///
/// 빌드: DuoCaptureControls.swift + DuoControlSpace.swift + DuoScreenLayout.swift + FramePreviewMath.swift와 함께 컴파일.
///
/// 미리보기 사각형·버튼 여백·배치 방식·회전 각도는 production과 같은 `DuoScreenLayout`에서 얻고,
/// 조작부 위치는 실제 DuoControlSpace/DuoCaptureControls/DuoControlPlacement를 렌더링해서 얻는다.
///
/// 안쪽 화면은 창 좌표 한 벌로 위치·탭·라벨을 정의한다(승인 2단계). 따라서 아래 검사는 모두
/// **창(scene) 좌표**로 한다. 1단계 RED의 "안쪽 화면에서 회전해도 물리 위치 불변" 가정은 이 결정으로 폐기했다.
///
/// 분류
/// - [REPRO]     증거 스크린샷(run.0Itggx/06-120-before.png, 10-open-before.png)의 실제 기하(469×669 창) 재현 = 기존 fallback.
/// - [GUARD]     반접힘 분할, division 없는 반접힘, 같은 창으로 돌아오면 같은 배치, 화면 밖 버튼 없음, 닫힌 화면 규칙.
/// - [TARGET]    넓은 안쪽 창: 가운데 실제 비율 미리보기, 왼쪽 빠른 옵션, 오른쪽 셔터·전환·썸네일. 세로 창은 fallback.
/// - [TRANSIENT] 회전 중 창 크기는 바뀌었는데 인터페이스 방향 값이 아직 이전인 프레임이 이후 배치를 바꾸지 않는다.
/// - [COLD]      이미 펼친 채 cold launch(힌지 통지 전/잘못된 최초값/카메라 통지 먼저)와 접었다 편 뒤가
///               같은 입력 기하면 같은 화면 상태·배치·글자 각도 (DuoDisplayState 공유).
/// - [IPAD]      iPad 창(힌지·division 없음, 창 자체가 회전)도 같은 기하 규칙을 따른다. 넓은 창은 안쪽 화면 배치,
///               Split View처럼 좁은 창은 일반 iPhone 배치.
@main
@MainActor
enum DuoInnerWideLayoutTests {
    static let railWidth: CGFloat = 96
    static var results: [(tag: String, message: String)] = []

    struct Layout {
        let space: DuoControlSpace
        let screen: DuoScreenLayout
        /// 창 크기
        let window: CGSize
        /// 창 좌표 미리보기
        let preview: CGRect
        /// 창 좌표 조작부 (터치 영역과 같은 변환을 거친 프레임)
        let controls: [String: CGRect]
    }

    static func main() {
        if #available(macOS 13.0, *) {
            reproduceEvidence()
            checkWideOpenTarget()
            checkFoldedSplit()
            checkFoldWithoutDivision()
            checkClosedRules()
            checkTransientSceneMismatch()
            checkColdLaunchMatchesSettled()
            checkColdWideWindowWithoutSwiftUIEvidence()
            checkDisplayStateFallbacks()
            checkIPadWindows()
        }
        if results.isEmpty {
            print("Duo inner wide layout checks passed")
            return
        }
        for tag in ["REPRO", "GUARD", "TARGET", "TRANSIENT", "COLD", "IPAD"] {
            let lines = results.filter { $0.tag == tag }
            print("[\(tag)] \(lines.count) failure(s)")
            for line in lines { print("  - \(line.message)") }
        }
        exit(1)
    }

    static func expect(_ condition: Bool, _ tag: String, _ message: @autoclosure () -> String) {
        if !condition { results.append((tag, message())) }
    }

    // MARK: - 증거 재현 (기존 fallback)

    /// 증거 PNG는 2853×2007px(@3x) = 951×669pt 안쪽 화면이다. 측정값(pt = px / 3):
    /// - 미리보기: x 241…710, y 21.8…647 → 469×625.3 (3:4 세로)
    /// - 빠른 옵션 줄: x 283.5…571.5 (288pt), 셔터 중심 (662, 317.5), 전환 y 10…62, 썸네일 y 573…625
    /// 469×669pt 창(좌우 241pt는 앱 창 밖)과 안전 영역 (0,0,34,0)일 때 정확히 일치한다(Hermes 실측 확인).
    /// 아래 좌표는 그 창 기준이다(스크린샷 x에서 241을 뺀 값). 세로 창이라 넓은 배치가 아닌 기존 fallback이어야 한다.
    @available(macOS 13.0, *)
    static func reproduceEvidence() {
        let tag = "REPRO"
        let window = CGSize(width: 469, height: 669)
        let l = layout(physical: window, insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0),
                       degrees: 0, posture: .open, portraitAspect: 3.0 / 4, previous: nil)
        expect(l.space.sideRail && !l.space.split && l.screen.style == .overlay, tag,
               "469×669 창에서 sideRail=true, split=false, style=overlay 기대 (style \(l.screen.style))")
        expect(near(l.preview, CGRect(x: 0, y: 21.83, width: 469, height: 625.33), 2), tag,
               "미리보기 \(describe(l.preview)) ≠ 증거 (0, 21.8, 469, 625.3)")
        guard let shutter = l.controls["shutter"], let options = l.controls["options"],
              let flip = l.controls["flip"], let gallery = l.controls["gallery"], let modes = l.controls["modes"] else {
            expect(false, tag, "조작부 프레임 누락 \(l.controls.keys.sorted())")
            return
        }
        expect(abs(shutter.midX - 421) <= 2 && abs(shutter.midY - 317.5) <= 2, tag,
               "셔터 \(describe(shutter)) ≠ 증거 중심 (421, 317.5)")
        expect(abs(options.minX - 42.5) <= 2 && abs(options.maxX - 330.5) <= 2, tag,
               "빠른 옵션 \(describe(options)) ≠ 증거 x 42.5…330.5")
        expect(near(flip, CGRect(x: 395, y: 10, width: 52, height: 52), 2), tag, "전환 \(describe(flip)) ≠ 증거")
        expect(near(gallery, CGRect(x: 395, y: 573, width: 52, height: 52), 2), tag, "썸네일 \(describe(gallery)) ≠ 증거")
        expect(abs(modes.midX - 186.5) <= 2 && abs(modes.maxY - 625) <= 2, tag, "사진/동영상 \(describe(modes)) ≠ 증거")
        // 증거의 겹침 자체: 설정 줄과 셔터가 미리보기 위에 얹힌다.
        expect(overlaps(options, l.preview) && overlaps(shutter, l.preview), tag,
               "증거와 달리 빠른 옵션/셔터가 미리보기와 겹치지 않음")
        // 이 창에는 미리보기 옆에 열을 둘 폭이 없다 → 승인된 규칙상 기존 fallback 대상.
        expect(window.width - l.preview.width < 2 * railWidth, tag, "469pt 창에 좌우 여백이 생김(전제 깨짐)")
    }

    // MARK: - 승인 목표

    /// 안쪽 화면 951×669. 가로 창(0°/180°)은 넓은 배치, 세로 창(±90°)은 기존 fallback.
    /// 시계/반시계 순서로 돌고 같은 창으로 돌아오면 같은 배치여야 한다.
    @available(macOS 13.0, *)
    static func checkWideOpenTarget() {
        let physical = CGSize(width: 951, height: 669)
        let cases: [(name: String, insets: EdgeInsets, portraitAspect: CGFloat)] = [
            ("1:1 안전(0,0,34,0)", EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0), 1),
            // 가로 4:3은 여백을 위해 비율을 지킨 채 최대 크기를 줄인다.
            ("4:3 안전(20,30,21,59)", EdgeInsets(top: 20, leading: 30, bottom: 21, trailing: 59), 3.0 / 4),
        ]
        for item in cases {
            for (name, sequence) in [("시계", [0.0, 90, 180, -90, 0]), ("반시계", [0.0, -90, 180, 90, 0])] {
                var anchor: DuoControlSpace.Anchor?
                var first: Layout?
                for degrees in sequence {
                    let l = layout(physical: physical, insets: item.insets, degrees: degrees, posture: .open,
                                   portraitAspect: item.portraitAspect, previous: anchor)
                    anchor = l.space.anchor
                    let label = "951×669 펼침 \(item.name) \(name) \(Int(degrees))°"
                    let window = CGRect(origin: .zero, size: l.window)
                    for (id, frame) in l.controls {
                        expect(window.insetBy(dx: -0.5, dy: -0.5).contains(frame), "GUARD",
                               "\(label): \(id) \(describe(frame)) 창 밖")
                    }
                    expect(l.space.sceneDegrees == 0, "GUARD",
                           "\(label): 안쪽 화면이 기기 기준 회전 좌표를 씀 sceneDegrees=\(l.space.sceneDegrees)")
                    if let first, degrees == sequence.first {
                        expect(near(l.preview, first.preview), "GUARD",
                               "\(label): 같은 창으로 돌아왔는데 미리보기 \(describe(first.preview)) → \(describe(l.preview))")
                        for (id, frame) in first.controls {
                            expect(l.controls[id].map { near($0, frame) } ?? false, "GUARD", "\(label): \(id) 위치 변화")
                        }
                    }
                    if first == nil { first = l }

                    let preview = l.preview
                    let landscapeWindow = l.window.width > l.window.height
                    let aspect = l.screen.previewLandscape ? 1 / item.portraitAspect : item.portraitAspect
                    expect(abs(preview.width / preview.height - aspect) < 0.001, "TARGET",
                           "\(label): 미리보기 비율 \(preview.width / preview.height) ≠ \(aspect)")
                    expect(l.screen.previewLandscape == landscapeWindow, "TARGET",
                           "\(label): 미리보기 방향이 창 모양과 다름 (기존 계약)")
                    expect(window.insetBy(dx: -0.5, dy: -0.5).contains(preview), "TARGET",
                           "\(label): 미리보기 \(describe(preview)) 창 밖")
                    guard landscapeWindow else {
                        expect(l.screen.style == .overlay, "TARGET", "\(label): 세로 창은 fallback이어야 함 (\(l.screen.style))")
                        continue
                    }
                    expect(l.screen.style == .columns, "TARGET", "\(label): 넓은 창인데 style \(l.screen.style)")
                    expect(abs(preview.midX - l.window.width / 2) <= 1, "TARGET",
                           "\(label): 미리보기 midX \(fmt(preview.midX)) ≠ 창 가운데 \(fmt(l.window.width / 2))")
                    for id in ["options", "shutter", "flip", "gallery"] {
                        guard let frame = l.controls[id] else {
                            expect(false, "TARGET", "\(label): \(id) 없음")
                            continue
                        }
                        expect(!overlaps(frame, preview), "TARGET",
                               "\(label): \(id) \(describe(frame))가 미리보기 \(describe(preview))와 겹침")
                    }
                    if let options = l.controls["options"] {
                        expect(options.maxX <= preview.minX, "TARGET",
                               "\(label): 빠른 옵션 \(describe(options))이 왼쪽 여백(x < \(fmt(preview.minX)))에 있지 않음")
                    }
                    for id in ["shutter", "flip", "gallery"] {
                        if let frame = l.controls[id] {
                            expect(frame.minX >= preview.maxX, "TARGET",
                                   "\(label): \(id) \(describe(frame))가 오른쪽 여백(x > \(fmt(preview.maxX)))에 있지 않음")
                        }
                    }
                }
            }
        }
    }

    // MARK: - 지켜야 할 동작

    /// 반접힘 division이 창을 나누면 미리보기 패널과 조작 패널로 나뉘고,
    /// 도구·빠른 옵션·배율을 포함한 어떤 조작도 사진과 접는 선을 덮지 않는다. 반접힘 상태로 돌려도 같다.
    @available(macOS 13.0, *)
    static func checkFoldedSplit() {
        let physical = CGSize(width: 951, height: 669)
        let insets = EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0)
        let fold = CGRect(x: 469.5, y: 0, width: 12, height: 669)
        for entry in [0.0, 90, -90, 180] {
            var anchor: DuoControlSpace.Anchor?
            for degrees in [entry, 90, 180, -90, 0] {
                let l = layout(physical: physical, insets: insets, degrees: degrees, posture: .folded, fold: fold,
                               portraitAspect: 3.0 / 4, previous: anchor)
                anchor = l.space.anchor
                let label = "951×669 반접힘 진입 \(Int(entry))° → \(Int(degrees))°"
                let window = CGRect(origin: .zero, size: l.window)
                let sceneFold = sceneRect(fold, screen: physical, degrees: degrees)
                expect(l.space.split && l.screen.style == .split, "GUARD", "\(label): division이 창을 나누는데 분할 안 됨")
                expect(window.insetBy(dx: -0.5, dy: -0.5).contains(l.preview) && !overlaps(l.preview, sceneFold), "GUARD",
                       "\(label): 미리보기 \(describe(l.preview))가 창 밖이거나 접는 선과 겹침")
                expect(l.controls.count == 7, "GUARD", "\(label): 조작 패널에 도구·옵션·배율이 모두 있어야 함 \(l.controls.keys.sorted())")
                for (id, frame) in l.controls {
                    expect(window.insetBy(dx: -0.5, dy: -0.5).contains(frame), "GUARD", "\(label): \(id) 창 밖")
                    expect(!overlaps(frame, l.preview), "GUARD", "\(label): \(id) \(describe(frame))가 사진을 덮음")
                    expect(!overlaps(frame, sceneFold), "GUARD", "\(label): \(id)가 접는 선과 겹침")
                }
            }
        }
    }

    /// 반접힘이어도 division이 이 창을 나누지 않으면(sceneFold == nil) 힌지 상태로 배치를 바꾸지 않는다.
    @available(macOS 13.0, *)
    static func checkFoldWithoutDivision() {
        let physical = CGSize(width: 951, height: 669)
        let insets = EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0)
        let start = layout(physical: physical, insets: insets, degrees: 0, posture: .open,
                           portraitAspect: 3.0 / 4, previous: nil)
        for degrees in [0.0, 90, -90, 180] {
            let open = layout(physical: physical, insets: insets, degrees: degrees, posture: .open,
                              portraitAspect: 3.0 / 4, previous: start.space.anchor)
            let folded = layout(physical: physical, insets: insets, degrees: degrees, posture: .folded,
                                portraitAspect: 3.0 / 4, previous: open.space.anchor)
            let label = "division 없는 반접힘 \(Int(degrees))°"
            expect(!folded.space.split && folded.screen == open.screen && near(folded.preview, open.preview), "GUARD",
                   "\(label): 미리보기 \(describe(open.preview)) → \(describe(folded.preview))")
            for (id, frame) in open.controls {
                expect(folded.controls[id].map { near($0, frame) } ?? false, "GUARD", "\(label): \(id) 이동")
            }
        }
    }

    /// 닫힌 바깥 화면은 기존 규칙(기기 기준 좌표, 넓은 배치 없음)을 유지한다.
    @available(macOS 13.0, *)
    static func checkClosedRules() {
        for degrees in [0.0, 90, -90, 180] {
            expect(DuoScreenLayout.sceneDegrees(closed: true, interfaceDegrees: degrees) == degrees, "GUARD",
                   "닫힌 화면 \(Int(degrees))°: 인터페이스 방향이 반영되지 않음")
            expect(DuoScreenLayout.sceneDegrees(closed: false, interfaceDegrees: degrees) == 0, "GUARD",
                   "안쪽 화면 \(Int(degrees))°: 창 좌표가 아님")
        }
        let cover = layout(physical: CGSize(width: 466, height: 678),
                           insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 85),
                           degrees: 0, posture: .closed, portraitAspect: 3.0 / 4, previous: nil)
        expect(cover.screen.style == .overlay && !cover.space.sideRail, "GUARD", "닫힌 바깥 화면 배치가 바뀜 (\(cover.screen.style))")
    }

    // MARK: - 회전 중 임시 불일치

    /// 창 크기·안전 영역은 새 방향인데 인터페이스 방향 값은 아직 0°인 프레임이 한 번 끼어도,
    /// 다음 프레임 배치는 깨끗한 회전과 같아야 한다.
    @available(macOS 13.0, *)
    static func checkTransientSceneMismatch() {
        let physical = CGSize(width: 951, height: 669)
        let insets = EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0)
        let start = layout(physical: physical, insets: insets, degrees: 0, posture: .open,
                           portraitAspect: 1, previous: nil)
        for degrees in [90.0, -90, 180] {
            let clean = layout(physical: physical, insets: insets, degrees: degrees, posture: .open,
                               portraitAspect: 1, previous: start.space.anchor)
            let transient = layout(physical: physical, insets: insets, degrees: degrees, posture: .open,
                                   portraitAspect: 1, previous: start.space.anchor, staleInterfaceDegrees: 0)
            let after = layout(physical: physical, insets: insets, degrees: degrees, posture: .open,
                               portraitAspect: 1, previous: transient.space.anchor)
            let label = "0° → \(Int(degrees))° (중간 프레임 인터페이스 방향 0°)"
            expect(near(after.preview, clean.preview), "TRANSIENT",
                   "\(label): 미리보기 \(describe(clean.preview)) → \(describe(after.preview)), "
                   + "anchor margins \(describe(start.space.anchor.margins)) → \(describe(transient.space.anchor.margins))")
            for (id, frame) in clean.controls {
                expect(after.controls[id].map { near($0, frame) } ?? false, "TRANSIENT",
                       "\(label): \(id) \(describe(frame)) → \(after.controls[id].map { describe($0) } ?? "없음")")
            }
        }
    }

    // MARK: - cold launch

    /// Hermes QA 03(cold launch, 이미 펼침) vs 18(0→120→180 뒤 안정): 같은 951×669 창, interface Landscape Left.
    /// 힌지 최초 통지가 없거나(nil) 닫힘으로 잘못 오거나, 카메라 방향 통지가 먼저 와도
    /// 이 창에 division이 보이면 접었다 편 뒤와 같은 화면 상태·배치·글자 각도여야 한다.
    @available(macOS 13.0, *)
    static func checkColdLaunchMatchesSettled() {
        let tag = "COLD"
        let physical = CGSize(width: 951, height: 669)
        // 18-open-left-settled-ax.txt: GeometryReader 951×635 → 아래 안전 영역 34
        let insets = EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0)
        var settledInput = DuoDisplayState.Inputs()
        settledInput.hingeClosed = false
        settledInput.hasDivision = true
        settledInput.windowLandscape = true
        let settled = DuoDisplayState(settledInput)
        expect(settled.inner && !settled.closed && innerOpen(settled) && !settled.rotatesGlyphs
               && settled.posture == .open, tag, "펼친 안쪽 화면 상태가 아님 \(settled)")
        // 접힌 바깥 화면에서 시작해 펼친 경우: 바깥 화면 anchor를 거쳐도 같은 배치여야 한다.
        let cover = layout(physical: CGSize(width: 466, height: 678),
                           insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 85),
                           degrees: 0, posture: .closed, portraitAspect: 3.0 / 4, previous: nil)
        let settledLayout = layout(physical: physical, insets: insets, degrees: 0, posture: settled.posture,
                                   portraitAspect: 3.0 / 4, previous: cover.space.anchor)
        expect(settledLayout.screen.style == .columns, tag, "접었다 편 뒤 넓은 배치가 아님 (\(settledLayout.screen.style))")

        let variants: [(String, Bool?, Bool?)] = [
            ("힌지 통지 전", nil, nil),
            ("힌지 최초값이 닫힘으로 옴", true, nil),
            ("카메라 방향(바깥)만 먼저 옴", nil, true),
            ("힌지 닫힘 + 카메라 바깥", true, true),
            ("카메라 방향(안쪽)만 먼저 옴", nil, false),
        ]
        for (name, hinge, outer) in variants {
            var input = settledInput
            input.hingeClosed = hinge
            input.outerCameraFacesView = outer
            let state = DuoDisplayState(input)
            expect(state == settled, tag, "cold \(name): 화면 상태 \(state) ≠ 접었다 편 뒤 \(settled)")
            let cold = layout(physical: physical, insets: insets, degrees: 0, posture: state.posture,
                              portraitAspect: 3.0 / 4, previous: nil)
            expect(cold.screen == settledLayout.screen && near(cold.preview, settledLayout.preview), tag,
                   "cold \(name): 미리보기 \(describe(cold.preview)) ≠ \(describe(settledLayout.preview))")
            for (id, frame) in settledLayout.controls {
                expect(cold.controls[id].map { near($0, frame) } ?? false, tag, "cold \(name): \(id) 위치 다름")
            }
            // 창 방향이 Landscape Left(-90°)로 들어와도 안쪽 화면 배치·글자는 창 좌표 그대로
            expect(DuoScreenLayout.sceneDegrees(closed: state.closed, interfaceDegrees: -90) == 0, tag,
                   "cold \(name): Landscape Left에서 안쪽 화면 배치가 회전함")
        }
    }

    /// fix2 cold-open 재현(v2/cold-open.png, 2853×2007): 실제 UIWindow는 951×669인데
    /// 앱 지원 방향이 아직 세로뿐이라 SwiftUI 루트가 세로(669×951 → 안전 영역 뒤 917×669 회전)로 그려진다.
    /// 그 상태의 SwiftUI 쪽 입력: division 없음, size class regular 아님, 창 세로, 힌지 nil 또는 stale 닫힘.
    /// 이 조합에서도 실제 넓은 창(두 축 ≥ 600)이면 안쪽 화면·펼친 안쪽 규칙(innerOpen)·글자 비회전이어야 한다.
    @available(macOS 13.0, *)
    static func checkColdWideWindowWithoutSwiftUIEvidence() {
        let tag = "COLD"
        var settledInput = DuoDisplayState.Inputs()
        settledInput.hingeClosed = false
        settledInput.hasDivision = true
        settledInput.windowLandscape = true
        settledInput.windowSize = CGSize(width: 951, height: 669)
        let settled = DuoDisplayState(settledInput)
        let hinges: [Bool?] = [nil, true]
        let outers: [Bool?] = [nil, true]
        // 951×669: 캡처 조건. 669×951: 회전 중 transient(창 크기만 먼저 바뀜).
        for window in [CGSize(width: 951, height: 669), CGSize(width: 669, height: 951)] {
            for hinge in hinges {
                for outer in outers {
                    for regular in [false, true] {
                        var input = DuoDisplayState.Inputs()
                        input.hingeClosed = hinge
                        input.outerCameraFacesView = outer
                        input.hasDivision = false
                        input.regularSizeClasses = regular
                        input.windowLandscape = false   // 회전 보정된 SwiftUI 루트는 세로로 보인다
                        input.windowSize = window
                        let state = DuoDisplayState(input)
                        let label = "cold 창 \(Int(window.width))×\(Int(window.height)) hinge \(String(describing: hinge)) "
                            + "outer \(String(describing: outer)) regular \(regular)"
                        expect(!state.closed && state.inner && innerOpen(state) && !state.rotatesGlyphs
                               && state.fixedControls && state.posture == .open, tag,
                               "\(label): 넓은 실제 창인데 \(state)")
                        expect(state == settled, tag, "\(label): 접었다 편 뒤 상태와 다름 \(state) ≠ \(settled)")
                        expect(DuoScreenLayout.sceneDegrees(closed: state.closed, interfaceDegrees: -90) == 0, tag,
                               "\(label): Landscape Left에서 배치가 기기 기준으로 회전함")
                    }
                }
            }
        }
        // 창이 951×669로 자리잡은 뒤의 배치는 넓은 배치다.
        let after = layout(physical: CGSize(width: 951, height: 669),
                           insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0),
                           degrees: 0, posture: settled.posture, portraitAspect: 3.0 / 4, previous: nil)
        expect(after.screen.style == .columns, tag, "cold 뒤 951×669 배치가 넓은 배치가 아님 (\(after.screen.style))")

        // 음성 대조: 긴 축만 길거나 좁은 창은 넓은 장면이 아니다.
        let narrow: [(String, CGSize)] = [
            ("일반 iPhone 가로", CGSize(width: 874, height: 402)), ("일반 iPhone 세로", CGSize(width: 402, height: 874)),
            ("큰 iPhone 가로", CGSize(width: 956, height: 440)),
            ("Duo 바깥 가로", CGSize(width: 678, height: 466)), ("Duo 바깥 세로", CGSize(width: 466, height: 678)),
            ("안쪽 Split View", CGSize(width: 469, height: 669)),
        ]
        for (name, window) in narrow {
            expect(!DuoDisplayState.isWideScene(window), tag, "\(name) \(window)이 넓은 장면으로 판정됨")
            var phone = DuoDisplayState.Inputs()
            phone.windowSize = window
            phone.windowLandscape = window.width > window.height
            let none = DuoDisplayState(phone)
            expect(!innerOpen(none) && !none.fixedControls && none.hingeClosed == nil && !none.rotatesGlyphs, tag,
                   "\(name): 근거 없는 창에서 Duo 규칙이 켜짐 \(none)")
            var cover = phone
            cover.hingeClosed = true
            let closed = DuoDisplayState(cover)
            expect(closed.closed && !innerOpen(closed) && closed.rotatesGlyphs, tag,
                   "\(name): 힌지 닫힘인데 바깥 화면 규칙이 아님 \(closed)")
        }
        // 안쪽 Split View(좁은 창)는 힌지·division으로 안쪽 화면을 판단한다.
        var split = DuoDisplayState.Inputs()
        split.windowSize = CGSize(width: 469, height: 669)
        split.hingeClosed = false
        expect(DuoDisplayState(split).inner && !DuoDisplayState(split).closed, tag, "좁은 안쪽 창 + 힌지 열림이 안쪽 화면이 아님")
    }

    /// 근거가 없으면 기존 일반 iPhone(세로 고정)·바깥 화면 규칙을 유지한다.
    static func checkDisplayStateFallbacks() {
        let tag = "GUARD"
        // 일반 iPhone(18 Pro): 힌지·division·카메라 통지 없음. 가로로 들고 있어도 Duo 규칙이 켜지지 않음.
        for landscape in [false, true] {
            var input = DuoDisplayState.Inputs()
            input.windowLandscape = landscape
            let phone = DuoDisplayState(input)
            expect(!innerOpen(phone) && !phone.fixedControls && !phone.inner && phone.hingeClosed == nil
                   && !phone.rotatesGlyphs, tag, "일반 iPhone(창 가로=\(landscape)) 규칙이 바뀜 \(phone)")
        }
        // 닫힌 바깥 화면: 힌지 닫힘 또는(힌지 통지 전) 바깥 카메라, division 없음 → 세로 고정, 글자만 회전
        let covers: [(Bool?, Bool?)] = [(true, nil), (nil, true), (true, false)]
        for (hinge, outer) in covers {
            var input = DuoDisplayState.Inputs()
            input.hingeClosed = hinge
            input.outerCameraFacesView = outer
            let state = DuoDisplayState(input)
            expect(state.closed && !innerOpen(state) && state.rotatesGlyphs && state.posture == .closed, tag,
                   "바깥 화면(hinge \(String(describing: hinge)), outer \(String(describing: outer))) 규칙이 바뀜 \(state)")
        }
        // 반접힘: 활성 division → folded
        var folded = DuoDisplayState.Inputs()
        folded.hingeClosed = false
        folded.hasDivision = true
        folded.divisionActive = true
        expect(DuoDisplayState(folded).posture == .folded, tag, "활성 division인데 folded가 아님")
    }

    // MARK: - iPad

    /// iPad는 힌지·division·Duo 카메라 통지가 없고, 앱이 네 방향을 모두 지원해 창 자체가 돈다.
    /// 전체 화면(11인치 1180×820, 13인치 1376×1032)과 큰 Split View 창은 넓은 장면이라 안쪽 화면 배치를 쓰고,
    /// 좁은 Split View·Slide Over 창은 일반 iPhone 배치를 쓴다.
    @available(macOS 13.0, *)
    static func checkIPadWindows() {
        let tag = "IPAD"
        let bottom = EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 0)
        let wide: [(name: String, window: CGSize, regular: Bool)] = [
            ("11인치 가로", CGSize(width: 1180, height: 820), true),
            ("11인치 세로", CGSize(width: 820, height: 1180), true),
            ("13인치 가로", CGSize(width: 1376, height: 1032), true),
            ("13인치 세로", CGSize(width: 1032, height: 1376), true),
            ("13인치 반반 Split View", CGSize(width: 678, height: 1032), false),
        ]
        for item in wide {
            var input = DuoDisplayState.Inputs()
            input.regularSizeClasses = item.regular
            input.windowLandscape = item.window.width > item.window.height
            input.windowSize = item.window
            let state = DuoDisplayState(input)
            expect(state.fixedControls && innerOpen(state) && state.posture == .open && !state.rotatesGlyphs
                   && state.hingeClosed == false, tag, "\(item.name) \(item.window): 넓은 창 규칙이 아님 \(state)")

            for aspect in [3.0 / 4, 9.0 / 16, 1] as [CGFloat] {
                let l = layout(physical: item.window, insets: bottom, degrees: 0, posture: state.posture,
                               portraitAspect: aspect, previous: nil)
                let label = "\(item.name) 비율 \(fmt(aspect))"
                let window = CGRect(origin: .zero, size: l.window)
                expect(l.space.sceneDegrees == 0 && !l.space.split && l.space.sideRail, tag,
                       "\(label): 창 좌표·오른쪽 셔터 열이 아님 (degrees \(l.space.sceneDegrees), sideRail \(l.space.sideRail))")
                expect(window.insetBy(dx: -0.5, dy: -0.5).contains(l.preview), tag,
                       "\(label): 미리보기 \(describe(l.preview)) 창 밖")
                let expected = l.screen.previewLandscape ? 1 / aspect : aspect
                expect(abs(l.preview.width / l.preview.height - expected) < 0.001, tag,
                       "\(label): 미리보기 비율 \(l.preview.width / l.preview.height) ≠ \(expected)")
                for (id, frame) in l.controls {
                    expect(window.insetBy(dx: -0.5, dy: -0.5).contains(frame), tag, "\(label): \(id) \(describe(frame)) 창 밖")
                }
                if item.window.width > item.window.height {
                    expect(l.screen.style == .columns, tag, "\(label): 가로 창인데 style \(l.screen.style)")
                    for id in ["shutter", "flip", "gallery", "options"] {
                        if let frame = l.controls[id] {
                            expect(!overlaps(frame, l.preview), tag, "\(label): \(id) \(describe(frame))가 미리보기와 겹침")
                        }
                    }
                } else {
                    expect(l.screen.style == .overlay, tag, "\(label): 세로 창은 fallback이어야 함 (\(l.screen.style))")
                }
            }
        }

        // 좁은 창(Split View 1/3·Slide Over, 11인치 반반): 넓은 장면이 아니고 compact → 일반 iPhone 배치
        let narrow: [CGSize] = [CGSize(width: 375, height: 1180), CGSize(width: 320, height: 820),
                                CGSize(width: 590, height: 820), CGSize(width: 504, height: 1032)]
        for window in narrow {
            var input = DuoDisplayState.Inputs()
            input.windowSize = window
            input.windowLandscape = window.width > window.height
            let state = DuoDisplayState(input)
            expect(!state.fixedControls && !state.inner && state.hingeClosed == nil && !state.rotatesGlyphs, tag,
                   "좁은 iPad 창 \(window): 일반 배치가 아님 \(state)")
        }
    }

    /// 예전 `DuoDisplayState.allowsLandscape`(= inner && !closed)를 대신하는 단언.
    /// 런타임 지원 방향 정책(AppDelegate·InterfaceOrientationPolicy)은 제거됐고, 지원 방향은
    /// Info.plist 정적 세로 선언 + UIRequiresFullScreen = NO로만 정한다. 그래서 이 값은 더 이상
    /// "가로 허용"이 아니라 "창 좌표 기반 펼친 안쪽 화면 규칙을 쓰는지"를 뜻하며, 판정식은 그대로다.
    static func innerOpen(_ state: DuoDisplayState) -> Bool {
        state.inner && !state.closed
    }

    // MARK: - 기하 계산

    /// `physical`은 기준 방향 0°의 화면, `insets`는 물리 안전 영역, `degrees`는 실제 창 회전.
    /// 회전 각도는 production과 같이 `DuoScreenLayout.sceneDegrees`를 거친다.
    /// `staleInterfaceDegrees`가 있으면 창 크기는 `degrees`로 돌았지만 인터페이스 방향 값은 이전 것을 넘긴다.
    @available(macOS 13.0, *)
    static func layout(physical: CGSize, insets: EdgeInsets, degrees: Double, posture: DuoControlSpace.Posture,
                       fold: CGRect? = nil, portraitAspect: CGFloat, previous: DuoControlSpace.Anchor?,
                       staleInterfaceDegrees: Double? = nil) -> Layout {
        let bounds = sceneRect(CGRect(origin: .zero, size: physical), screen: physical, degrees: degrees)
        let physicalSafe = CGRect(x: insets.leading, y: insets.top,
                                  width: physical.width - insets.leading - insets.trailing,
                                  height: physical.height - insets.top - insets.bottom)
        let sceneDegrees = DuoScreenLayout.sceneDegrees(closed: posture == .closed,
                                                        interfaceDegrees: staleInterfaceDegrees ?? degrees)
        let space = DuoControlSpace(sceneSize: bounds.size,
                                    safeBounds: sceneRect(physicalSafe, screen: physical, degrees: degrees),
                                    sceneDegrees: sceneDegrees, posture: posture,
                                    sceneFold: fold.map { sceneRect($0, screen: physical, degrees: degrees) },
                                    previous: previous)
        let screen = DuoScreenLayout(space: space, portraitAspect: portraitAspect, railWidth: railWidth)
        let bleed = space.controlsBleed
        let columns = screen.style == .columns

        var frames: [String: CGRect] = [:]
        func probe(_ id: String, _ width: CGFloat?, _ height: CGFloat) -> some View {
            GeometryReader { proxy in
                let _ = frames[id] = proxy.frame(in: .named("scene"))
                Color.white
            }
            .frame(width: width, height: height)
        }
        // 크기는 현재 앱의 실제 조작부와 같다. 빠른 옵션: 가로 줄 288×54(증거 측정),
        // 넓은 배치의 세로 열은 항목 52×44 다섯 개 + 간격 4 + 여백(가로 6·세로 5) = 64×246.
        let view = DuoCaptureControls(
            landscape: space.sideRail, railWidth: railWidth, safeArea: screen.safeArea, columns: columns,
            tools: probe("tools", nil, 44),
            options: probe("options", columns ? 64 : 288, columns ? 246 : 54),
            lenses: probe("lenses", 166, 50),
            modes: probe("modes", 92, 44), shutter: probe("shutter", 78, 78),
            gallery: probe("gallery", 52, 52), flip: probe("flip", 52, 52)
        )
        .frame(width: bleed.width, height: bleed.height)
        .position(x: bleed.midX, y: bleed.midY)
        .modifier(DuoControlPlacement(space: space))
        .frame(width: bounds.width, height: bounds.height)
        .coordinateSpace(name: "scene")
        precondition(ImageRenderer(content: view).cgImage != nil, "Duo controls failed to render")
        return Layout(space: space, screen: screen, window: bounds.size, preview: screen.preview, controls: frames)
    }

    /// UIKit 창에 보이는 물리 사각형 (DuoCaptureControlsTests와 같은 독립 기대값 행렬)
    static func sceneRect(_ r: CGRect, screen: CGSize, degrees: Double) -> CGRect {
        switch degrees {
        case 90:
            return CGRect(x: r.minY, y: screen.width - r.maxX, width: r.height, height: r.width)
        case -90:
            return CGRect(x: screen.height - r.maxY, y: r.minX, width: r.height, height: r.width)
        case 180:
            return CGRect(x: screen.width - r.maxX, y: screen.height - r.maxY, width: r.width, height: r.height)
        default: return r
        }
    }

    static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = a.intersection(b)
        return !overlap.isNull && overlap.width > 0.5 && overlap.height > 0.5
    }

    static func near(_ a: CGRect, _ b: CGRect, _ tolerance: CGFloat = 1) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    static func fmt(_ value: CGFloat) -> String { String(format: "%.1f", Double(value)) }

    static func describe(_ r: CGRect) -> String {
        "(\(fmt(r.minX)), \(fmt(r.minY)), \(fmt(r.width))×\(fmt(r.height)))"
    }

    static func describe(_ e: EdgeInsets) -> String {
        "(t \(fmt(e.top)), l \(fmt(e.leading)), b \(fmt(e.bottom)), r \(fmt(e.trailing)))"
    }
}
