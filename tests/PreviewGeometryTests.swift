import CoreGraphics

@main
enum PreviewGeometryTests {
    static func main() {
        // 전환 직후 픽셀 배열이 그대로여도 표시 영역이 바뀔 수 있다.
        let pixels = CGSize(width: 1440, height: 1080)
        let selfie = CGSize(width: 810, height: 1080)
        for display in [pixels, .zero, selfie, pixels] {
            let actual = FramePreviewMath.previewSize(pixels: pixels, presentation: display)
            precondition(actual == (display == .zero ? pixels : display), "표시 비율 전환 누락: \(actual)")
        }
        precondition(FramePreviewMath.previewSize(pixels: pixels, presentation: CGSize(width: 0, height: 1080)) == pixels)

        // 정사각형 센서의 동적 비율: 회전한 영상이 미리보기와 같은 모양이어야 한다.
        // iPhone Duo 바깥 화면(세로, 270°)은 4:3 버퍼를 돌려 세로 영상을 만든다. 3:4면 가로 영상이 된다.
        precondition(FramePreviewMath.prefersLandscapeBuffer(previewLandscape: false, rotationQuarters: 3))
        precondition(FramePreviewMath.prefersLandscapeBuffer(previewLandscape: false, rotationQuarters: 1))
        // iPhone 17처럼 세로로 장착된 센서(0°)는 세로 화면에 3:4 버퍼를 그대로 쓴다.
        precondition(!FramePreviewMath.prefersLandscapeBuffer(previewLandscape: false, rotationQuarters: 0))
        precondition(!FramePreviewMath.prefersLandscapeBuffer(previewLandscape: false, rotationQuarters: 2))
        precondition(FramePreviewMath.prefersLandscapeBuffer(previewLandscape: true, rotationQuarters: 0))
        precondition(!FramePreviewMath.prefersLandscapeBuffer(previewLandscape: true, rotationQuarters: 3))
        for turns in 0..<4 {
            for previewLandscape in [false, true] {
                let landscapeBuffer = FramePreviewMath.prefersLandscapeBuffer(previewLandscape: previewLandscape,
                                                                              rotationQuarters: turns)
                let buffer = landscapeBuffer ? CGSize(width: 4032, height: 3024) : CGSize(width: 3024, height: 4032)
                let shown = turns.isMultiple(of: 2) ? buffer : CGSize(width: buffer.height, height: buffer.width)
                precondition((shown.width > shown.height) == previewLandscape, "회전한 영상 방향 불일치: \(turns)")
            }
        }
        let sensor = CGPoint(x: 0.8, y: 0.25)
        let buffer = CGSize(width: 400, height: 300)
        let portrait = CGSize(width: 300, height: 400)
        let landscape = CGSize(width: 400, height: 300)
        checkProjection(sensor, CGPoint(x: 225, y: 320), portrait, buffer, rotation: 1)
        checkProjection(sensor, CGPoint(x: 320, y: 75), landscape, buffer, rotation: 0)
        checkProjection(sensor, CGPoint(x: 75, y: 320), portrait, buffer, rotation: 1, mirrored: true)
        checkProjection(sensor, CGPoint(x: 80, y: 75), landscape, buffer, rotation: 0, mirrored: true)
        // 같은 영상이 이미 커넥션에서 90도 회전해서 들어오는 경우.
        checkProjection(sensor, CGPoint(x: 225, y: 320), portrait, portrait, rotation: 0, connection: 1)
        checkProjection(sensor, CGPoint(x: 320, y: 75), landscape, portrait, rotation: 3, connection: 1)
        checkProjection(sensor, CGPoint(x: 80, y: 225), landscape, buffer, rotation: 2)
        // 정사각형 미리보기에서는 좌우 각 50pt가 잘린다.
        checkProjection(sensor, CGPoint(x: 270, y: 75), CGSize(width: 300, height: 300), buffer, rotation: 0)

        // 초점 좌표에 사용하는 중앙 크롭은 회전해도 원본 비율을 유지한다.
        for view in [CGSize(width: 466, height: 621.33), landscape, portrait] {
            for input in [buffer, portrait, CGSize(width: 400, height: 400)] {
                for turns in 0..<4 {
                    let layer = FramePreviewMath.displaySize(viewSize: view, bufferSize: input, rotationQuarters: turns)
                    precondition(abs(layer.width / input.width - layer.height / input.height) < 0.0001,
                                 "Nonuniform preview: \(input) → \(layer)")
                    let visible = turns.isMultiple(of: 2) ? view : CGSize(width: view.height, height: view.width)
                    precondition(abs(min(layer.width / visible.width, layer.height / visible.height) - 1) < 0.0001)
                }
            }
        }

        let wide = CGSize(width: 800, height: 360)
        for viewport in [wide, portrait, landscape] {
            for aspect: CGFloat in [1, 4.0 / 3, 16.0 / 9, 3.0 / 4, 9.0 / 16] {
                for inset: CGFloat in [0, 20, 50] {
                    let padding = FramePreviewMath.trailingPadding(viewport: viewport, aspect: aspect,
                                                                  railWidth: 96, safeAreaInset: inset)
                    let imageWidth = min(viewport.width, viewport.height * aspect)
                    precondition(viewport.width - padding >= imageWidth - 0.0001)
                    let imageRight = (viewport.width - padding + imageWidth) / 2
                    let railLeft = viewport.width - inset - 96
                    let overlap = max(0, imageRight - railLeft)
                    precondition(abs(overlap - max(0, imageWidth - railLeft)) < 0.0001)
                }
            }
        }
        print("Preview geometry checks passed")
    }

    static func checkProjection(_ sensor: CGPoint, _ expected: CGPoint, _ view: CGSize,
                                _ buffer: CGSize, rotation: Int, connection: Int = 0, mirrored: Bool = false) {
        guard let transform = FramePreviewMath.deviceToViewTransform(viewSize: view, bufferSize: buffer,
                                                                     rotationQuarters: rotation, mirrored: mirrored,
                                                                     connectionQuarters: connection) else {
            preconditionFailure("Missing transform for a nonempty preview")
        }
        let drawn = sensor.applying(transform)
        let tapped = expected.applying(transform.inverted())
        precondition(abs(drawn.x - expected.x) < 0.0001 && abs(drawn.y - expected.y) < 0.0001)
        precondition(abs(tapped.x - sensor.x) < 0.0001 && abs(tapped.y - sensor.y) < 0.0001)
    }
}
