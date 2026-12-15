import Foundation
import Photos

@main
struct LockedCaptureImportTests {
    static func main() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let missing = await LockedCaptureImporter.transfer(at: directory) { _, _, _, _ in
            fatalError("Unexpected save")
        }
        guard !missing else { print("FAIL: unreadable session released"); exit(1) }
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: directory) }
        let photo = directory.appendingPathComponent("a.heic")
        let movie = directory.appendingPathComponent("b.mov")
        try Data([1]).write(to: photo)
        try Data([2]).write(to: movie)
        var saved: [String] = []
        // PhotoKit 이동 계약을 모사한다. 복사 후 별도 삭제가 필요한 요청은 허용하지 않는다.
        func move(_ file: URL, _ type: PHAssetResourceType, _ date: Date,
                  _ options: PHAssetResourceCreationOptions) async -> Error? {
            guard options.shouldMoveFile else { print("FAIL: separate deletion required"); exit(1) }
            precondition(type == (file.lastPathComponent == "a.heic" ? .photo : .video))
            do { try fm.removeItem(at: file) } catch { return error }
            saved.append(file.lastPathComponent)
            return nil
        }
        let partial = await LockedCaptureImporter.transfer(at: directory) { file, type, date, options in
            if type == .video { return CocoaError(.fileWriteNoPermission) }
            return await move(file, type, date, options)
        }
        precondition(!partial && saved == ["a.heic"] && fm.fileExists(atPath: movie.path))
        let retry = await LockedCaptureImporter.transfer(at: directory, save: move)
        precondition(retry && saved == ["a.heic", "b.mov"])
        let empty = await LockedCaptureImporter.transfer(at: directory, save: move)
        precondition(empty && saved.count == 2)
        try Data([3]).write(to: photo)
        let changed = await LockedCaptureImporter.transfer(at: directory) { file, type, date, options in
            do { try Data([4]).write(to: movie) } catch { fatalError("Fixture failed: \(error)") }
            return await move(file, type, date, options)
        }
        guard !changed else { print("FAIL: new capture discarded"); exit(1) }
        try Data([5]).write(to: directory.appendingPathComponent(".pending.jpg"))
        let writing = await LockedCaptureImporter.transfer(at: directory, save: move)
        precondition(!writing && saved.last == "b.mov")
        print("Locked capture import checks passed")
    }
}
