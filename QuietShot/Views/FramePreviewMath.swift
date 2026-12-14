import CoreGraphics

/// 미리보기 회전·반전·화면 채우기 계산 (순수 함수)
enum FramePreviewMath {

    // 표시 영역과 픽셀 종횡비를 반영하되 메타데이터가 없으면 실제 버퍼 크기를 쓴다.
    static func previewSize(pixels: CGSize, presentation: CGSize) -> CGSize {
        guard presentation.width.isFinite, presentation.height.isFinite,
              presentation.width > 0, presentation.height > 0 else { return pixels }
        return presentation
    }

    static func quarterTurns(_ angle: CGFloat) -> Int {
        var normalized = angle.truncatingRemainder(dividingBy: 360)
        if normalized < 0 { normalized += 360 }
        return Int((normalized / 90).rounded()) % 4
    }

    /// 버퍼를 rotationQuarters만큼 돌려 보여 줄 때 미리보기와 같은 모양이 되려면 버퍼가 가로(4:3)여야 하는지.
    /// 정사각형 센서의 동적 비율은 버퍼 좌표 기준이다(3:4 → 3024×4032). 90°·270° 회전은 가로세로를 바꾼다.
    static func prefersLandscapeBuffer(previewLandscape: Bool, rotationQuarters: Int) -> Bool {
        let swapsAxes = !rotationQuarters.isMultiple(of: 2)
        return previewLandscape != swapsAxes
    }

    /// 회전 전 레이어 크기. 실제 픽셀에 동일한 배율을 적용하고 중앙에서 자른다.
    static func displaySize(viewSize: CGSize, bufferSize: CGSize, rotationQuarters: Int) -> CGSize {
        guard viewSize.width > 0, viewSize.height > 0, bufferSize.width > 0, bufferSize.height > 0 else {
            return .zero
        }
        let layerSize = rotationQuarters % 2 == 1
            ? CGSize(width: viewSize.height, height: viewSize.width)
            : viewSize
        let scale = max(layerSize.width / bufferSize.width, layerSize.height / bufferSize.height)
        return CGSize(width: bufferSize.width * scale, height: bufferSize.height * scale)
    }

    /// 센서의 정규화된 좌표를 미리보기 좌표로 옮긴다. 탭은 같은 변환의 역행렬을 사용한다.
    static func deviceToViewTransform(viewSize: CGSize,
                                      bufferSize: CGSize,
                                      rotationQuarters: Int,
                                      mirrored: Bool,
                                      connectionQuarters: Int) -> CGAffineTransform? {
        guard viewSize.width > 0, viewSize.height > 0, bufferSize.width > 0, bufferSize.height > 0 else {
            return nil
        }
        let size = displaySize(viewSize: viewSize, bufferSize: bufferSize, rotationQuarters: rotationQuarters)
        return CGAffineTransform(translationX: -0.5, y: -0.5)
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(connectionQuarters) * .pi / 2))
            .concatenating(CGAffineTransform(scaleX: size.width, y: size.height))
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(rotationQuarters) * .pi / 2))
            .concatenating(CGAffineTransform(scaleX: mirrored ? -1 : 1, y: 1))
            .concatenating(CGAffineTransform(translationX: viewSize.width / 2, y: viewSize.height / 2))
    }

    /// 전체 화면을 채우는 미리보기에서 안전 영역 안쪽의 셔터 열에 양보할 수 있는 폭.
    static func trailingPadding(viewport: CGSize, aspect: CGFloat,
                                railWidth: CGFloat, safeAreaInset: CGFloat) -> CGFloat {
        let spareWidth = max(0, viewport.width - viewport.height * aspect)
        return min(railWidth + safeAreaInset, spareWidth)
    }
}
