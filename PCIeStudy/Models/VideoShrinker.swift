import AVFoundation
import Foundation

/// 取り込んだ動画を小さくする（画面収録はそのままだと 10 分で 1〜2 GB になることがある）
///
/// - 720p に縮める：見た目はほぼそのままで、だいたい 1/3〜1/5 になる
/// - 音声だけ残す：m4a にして 10 分で 10 MB ほど。文字起こし・訳・フレーズはそのまま使える
enum VideoShrinker {
    enum Failure: LocalizedError {
        case cannotExport
        case notSmaller

        var errorDescription: String? {
            switch self {
            case .cannotExport: "この動画は変換できませんでした。"
            case .notSmaller: "すでに十分小さいので、そのままにしました。"
            }
        }
    }

    /// 取り込むときに小さくするか（設定。既定はオン）
    static var shrinksOnImport: Bool {
        get { UserDefaults.standard.object(forKey: "shrinkVideoOnImport") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "shrinkVideoOnImport") }
    }

    /// ファイルの大きさ（バイト）
    static func size(of url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    /// 720p に縮めたファイルを EnglishClips に作って返す（元のファイルは消さない）。小さくならなければ作ったものを消して失敗にする
    static func shrinkTo720p(_ source: URL) async throws -> URL {
        let asset = AVURLAsset(url: source)
        let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
        guard !videoTracks.isEmpty else { throw Failure.notSmaller }
        return try await export(asset, preset: AVAssetExportPreset1280x720, fileType: .mp4,
                                pathExtension: "mp4", source: source)
    }

    /// 音声だけの m4a を EnglishClips に作って返す（元のファイルは消さない）
    static func extractAudio(_ source: URL) async throws -> URL {
        try await export(AVURLAsset(url: source), preset: AVAssetExportPresetAppleM4A, fileType: .m4a,
                         pathExtension: "m4a", source: source)
    }

    /// 取り込んだ直後に呼ぶ：設定がオンなら 720p に縮め、小さくなったら元のファイルを消して新しいほうを返す
    static func shrinkAfterImport(_ url: URL) async -> URL {
        guard shrinksOnImport else { return url }
        guard let smaller = try? await shrinkTo720p(url) else { return url }
        try? FileManager.default.removeItem(at: url)
        return smaller
    }

    private static func export(_ asset: AVURLAsset, preset: String, fileType: AVFileType,
                               pathExtension: String, source: URL) async throws -> URL {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw Failure.cannotExport }
        let destination = EnglishStore.newFileURL(pathExtension: pathExtension)
        session.outputURL = destination
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = false
        await session.export()
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: destination)
            throw session.error ?? Failure.cannotExport
        }
        // 小さくならなかったら意味がないので、元のままにする
        guard size(of: destination) < size(of: source) else {
            try? FileManager.default.removeItem(at: destination)
            throw Failure.notSmaller
        }
        return destination
    }
}
