import Foundation
import Photos
#if canImport(LockedCameraCapture)
import LockedCameraCapture
#endif

/// 잠금 화면 캡처 확장(QuietShotCapture)이 사진 보관함에 바로 저장하지 못하고 세션 폴더에 남긴 사진·동영상을
/// 앱에서 사진 보관함으로 옮긴다. 확장은 사진 보관함 권한이 있으면 바로 저장하므로 대개 옮길 파일이 없다.
///
/// 이 파일은 앱 타깃에만 들어간다. LockedCameraCapture는 iOS 18 프레임워크라 앱(iOS 17+)은 약하게 링크한다
/// (OTHER_LDFLAGS `-weak_framework LockedCameraCapture`).
enum LockedCaptureImporter {

    /// 앱 실행 시 한 번 호출. 이전 세션 폴더를 처리한 뒤 새로 생기는 폴더도 계속 처리한다.
    static func start() {
        #if canImport(LockedCameraCapture)
        guard #available(iOS 18.0, *) else { return }
        Task.detached(priority: .utility) {
            for await update in LockedCameraCaptureManager.shared.sessionContentUpdates {
                switch update {
                case .initial(let urls):
                    for url in urls { await LockedCaptureImporter.importContent(at: url) }
                case .added(let url):
                    await LockedCaptureImporter.importContent(at: url)
                case .removed:
                    break
                @unknown default:
                    break
                }
            }
        }
        #endif
    }

    #if canImport(LockedCameraCapture)
    /// 폴더의 사진·동영상을 모두 옮기면 시스템에 폴더를 돌려준다(삭제). 하나라도 실패하면 다음 실행 때 다시 시도한다.
    @available(iOS 18.0, *)
    private static func importContent(at directory: URL) async {
        let complete = await transfer(at: directory) { file, type, date, options in
            await withCheckedContinuation { continuation in
                PhotoLibrarySaver.saveFile(at: file, type: type, creationDate: date, options: options) {
                    continuation.resume(returning: $0)
                }
            }
        }
        guard complete else { return }
        try? await LockedCameraCaptureManager.shared.invalidateSessionContent(at: directory)
    }
    #endif

    static func transfer(at directory: URL,
                         save: (URL, PHAssetResourceType, Date, PHAssetResourceCreationOptions) async -> Error?) async -> Bool {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
        ) else { return false }
        var failed = false
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let type = resourceType(for: file) else { continue }
            let date = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
            // PhotoKit이 저장에 성공한 경우에만 원본을 이동한다. 별도 삭제 실패로 인한 중복 저장을 막는다.
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = true
            if await save(file, type, date, options) != nil { failed = true }
        }
        // 처리 중 추가된 파일이나 쓰는 중인 숨김 파일이 있으면 세션을 보존한다.
        guard !failed, let remaining = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return false
        }
        return remaining.isEmpty
    }

    private static func resourceType(for file: URL) -> PHAssetResourceType? {
        switch file.pathExtension.lowercased() {
        case "heic", "jpg", "jpeg": return .photo
        case "mov": return .video
        default: return nil
        }
    }
}