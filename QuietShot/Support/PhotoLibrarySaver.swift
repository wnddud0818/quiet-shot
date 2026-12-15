import CoreLocation
import Foundation
import Photos

/// 사진 보관함 저장 ("사진 추가 전용" 권한만 사용)
enum PhotoLibrarySaver {

    enum SaveError: LocalizedError {
        case notAuthorized

        var errorDescription: String? {
            "사진 보관함 접근 권한이 없습니다. 설정 > QuietShot > 사진에서 '사진 추가만'을 허용해 주세요."
        }
    }

    /// 잠금 화면 캡처 확장 전용: 사진 보관함에 바로 저장할 수 없을 때(권한이 아직 없을 때) 파일을 남겨 둘
    /// 세션 폴더(`LockedCameraCaptureSession.sessionContentURL`). 앱이 다음에 실행될 때
    /// LockedCaptureImporter가 사진 보관함으로 옮긴다. 앱에서는 항상 nil이다.
    static var pendingDirectory: URL?

    static func requestAuthorizationIfNeeded() {
        // 잠금 화면 위에서는 권한을 묻지 않는다 (권한이 없으면 세션 폴더에 남겼다가 앱에서 저장)
        guard pendingDirectory == nil else { return }
        if PHPhotoLibrary.authorizationStatus(for: .addOnly) == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in }
        }
    }

    static var canRequestOrSave: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        return status == .authorized || status == .limited || status == .notDetermined || pendingDirectory != nil
    }

    /// 잠금 화면 캡처 확장에서 사진 보관함 대신 세션 폴더에 남기게 되는지
    static var defersToApp: Bool {
        guard pendingDirectory != nil else { return false }
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        return status != .authorized && status != .limited
    }

    /// - Parameters:
    ///   - location: 사진 앱의 지도/장소 정보에도 반영 (파일 EXIF GPS와 별개로 에셋에 기록)
    ///   - creationDate: 사진 앱의 촬영 일시
    static func save(_ data: Data,
                     format: SaveFormat,
                     location: CLLocation?,
                     creationDate: Date,
                     completion: @escaping (Error?) -> Void) {
        createAsset(location: location, creationDate: creationDate, completion: completion, addResource: { request in
            let options = PHAssetResourceCreationOptions()
            options.uniformTypeIdentifier = format.utType.identifier
            request.addResource(with: .photo, data: data, options: options)
        }, writePending: { file in
            try data.write(to: file)
        }, pendingExtension: format == .heic ? "heic" : "jpg")
    }

    static func saveMovie(at url: URL, location: CLLocation?, creationDate: Date, completion: @escaping (Error?) -> Void) {
        createAsset(location: location, creationDate: creationDate, completion: completion, addResource: { request in
            request.addResource(with: .video, fileURL: url, options: nil)
        }, writePending: { file in
            try FileManager.default.copyItem(at: url, to: file)
        }, pendingExtension: "mov")
    }

    /// 잠금 화면 세션의 촬영본을 사진 보관함으로 옮긴다.
    static func saveFile(at url: URL, type: PHAssetResourceType, creationDate: Date,
                         options: PHAssetResourceCreationOptions, completion: @escaping (Error?) -> Void) {
        createAsset(location: nil, creationDate: creationDate, completion: completion, addResource: { request in
            request.addResource(with: type, fileURL: url, options: options)
        })
    }

    private static func createAsset(location: CLLocation?, creationDate: Date, completion: @escaping (Error?) -> Void,
                                    addResource: @escaping (PHAssetCreationRequest) -> Void,
                                    writePending: ((URL) throws -> Void)? = nil,
                                    pendingExtension: String = "") {
        let perform = {
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                addResource(request)
                request.creationDate = creationDate
                if let location {
                    request.location = location
                }
            }, completionHandler: { _, error in
                completion(error)
            })
        }

        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .authorized || status == .limited {
            perform()
            return
        }
        // 잠금 화면 캡처 확장: 권한을 묻지 않고 세션 폴더에 남긴다.
        if let directory = pendingDirectory, let writePending {
            completion(Self.writePendingFile(in: directory, extension: pendingExtension, write: writePending))
            return
        }
        switch status {
        case .notDetermined:
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                if status == .authorized || status == .limited {
                    perform()
                } else {
                    completion(SaveError.notAuthorized)
                }
            }
        default:
            completion(SaveError.notAuthorized)
        }
    }

    /// 숨김 이름으로 다 쓴 뒤 최종 이름으로 바꾼다. 앱이 같은 폴더를 읽는 중이어도 쓰다 만 파일을 가져가지 않는다.
    private static func writePendingFile(in directory: URL, extension ext: String, write: (URL) throws -> Void) -> Error? {
        let name = "QuietShot-\(Int64(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(8)).\(ext)"
        let partial = directory.appendingPathComponent("." + name)
        let final = directory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try write(partial)
            try FileManager.default.moveItem(at: partial, to: final)
            return nil
        } catch {
            try? FileManager.default.removeItem(at: partial)
            return error
        }
    }
}
