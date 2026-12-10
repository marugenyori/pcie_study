import SwiftUI

/// 容量の管理：取り込んだ動画の大きさを見て、小さくしたり消したりする
struct StorageView: View {
    @Environment(EnglishStore.self) private var store
    @State private var sizes: [UUID: Int64] = [:]
    @State private var voiceBytes: Int64 = 0
    @State private var shrinksOnImport = VideoShrinker.shrinksOnImport
    /// 処理中の動画と、その説明
    @State private var working: UUID?
    @State private var workingText = ""
    @State private var isBulkRunning = false
    @State private var message: String?
    @State private var confirming: Action?

    private enum Action: Identifiable {
        case shrinkAll, audioOnly(UUID), removeVideo(UUID), removeVoices
        var id: String {
            switch self {
            case .shrinkAll: "shrinkAll"
            case .audioOnly(let id): "audio-\(id)"
            case .removeVideo(let id): "remove-\(id)"
            case .removeVoices: "voices"
            }
        }
    }

    private var videoBytes: Int64 { sizes.values.reduce(0, +) }

    /// 大きい順（ファイルのない動画は出さない）
    private var clipsBySize: [EnglishClip] {
        store.clips.filter { (sizes[$0.id] ?? 0) > 0 }
            .sorted { (sizes[$0.id] ?? 0) > (sizes[$1.id] ?? 0) }
    }

    var body: some View {
        List {
            Section {
                row("動画", bytes: videoBytes, symbol: "film")
                row("PC の声（英語で聞く）", bytes: voiceBytes, symbol: "waveform")
            } header: {
                Text("使っている容量")
            } footer: {
                Text("文字起こし・訳・フレーズ帳はとても小さいので、ここには出していません。動画ファイルを消しても、それらは残ります。")
            }

            Section {
                Toggle("取り込むときに 720p に縮める", isOn: $shrinksOnImport)
                    .onChange(of: shrinksOnImport) { _, value in VideoShrinker.shrinksOnImport = value }
                Button {
                    confirming = .shrinkAll
                } label: {
                    Label("すべての動画を 720p に縮める", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .disabled(isBusy || clipsBySize.isEmpty)
                Button {
                    let removed = store.removeUnusedFiles()
                    message = "使われていないファイルを \(Self.format(removed)) 消しました。"
                    refresh()
                } label: {
                    Label("使われていないファイルを消す", systemImage: "sparkles")
                }
                .disabled(isBusy)
            } header: {
                Text("まとめて")
            } footer: {
                Text("画面収録は 10 分で 1〜2 GB になることがあります。720p にすると見た目はほぼそのままで、だいたい 1/3〜1/5 になります（1 本に 1〜2 分かかります。アプリを開いたままにしてください）。")
            }

            if isBusy {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(workingText).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            if let message {
                Section {
                    Text(message).font(.subheadline)
                }
            }

            Section {
                if clipsBySize.isEmpty {
                    Text("iPhone に保存している動画はありません").foregroundStyle(.secondary)
                }
                ForEach(clipsBySize) { clip in
                    clipRow(clip)
                }
            } header: {
                Text("動画（大きい順）")
            } footer: {
                Text("「音声だけ残す」にすると映像は見られなくなりますが、再生・文字起こし・訳・曲の検索は使えます。「動画ファイルを消す」にしても、PC に保存した YouTube の動画なら再生画面から受け取り直せます。")
            }

            if voiceBytes > 0 {
                Section {
                    Button(role: .destructive) {
                        confirming = .removeVoices
                    } label: {
                        Label("保存した PC の声を消す（\(Self.format(voiceBytes))）", systemImage: "trash")
                    }
                    .disabled(isBusy)
                } footer: {
                    Text("消しても、PC につながっていれば読み上げはそのまま使えます。「英語で聞く」からいつでもダウンロードし直せます。")
                }
            }
        }
        .screenBackground()
        .navigationTitle("容量の管理")
        .onAppear(perform: refresh)
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirming != nil },
                                                             set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible, presenting: confirming) { action in
            switch action {
            case .shrinkAll:
                Button("縮める") { Task { await shrinkAll() } }
            case .audioOnly(let id):
                Button("音声だけ残す", role: .destructive) { Task { await keepAudioOnly(id) } }
            case .removeVideo(let id):
                Button("動画ファイルを消す", role: .destructive) {
                    store.removeVideoFile(of: id)
                    refresh()
                }
            case .removeVoices:
                Button("消す", role: .destructive) {
                    VoiceCache.removeAll()
                    refresh()
                }
            }
            Button("キャンセル", role: .cancel) {}
        }
    }

    private var isBusy: Bool { working != nil || isBulkRunning }

    private var confirmTitle: String {
        switch confirming {
        case .shrinkAll: "すべての動画を 720p に縮めますか？"
        case .audioOnly: "映像を消して、音声だけ残しますか？"
        case .removeVideo: "動画ファイルを消しますか？（文字起こし・訳は残ります）"
        case .removeVoices: "保存した PC の声を消しますか？"
        case nil: ""
        }
    }

    private func row(_ title: String, bytes: Int64, symbol: String) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Text(Self.format(bytes)).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func clipRow(_ clip: EnglishClip) -> some View {
        HStack(spacing: 12) {
            Image(systemName: clip.fileName.hasSuffix(".m4a") ? "waveform" : "film")
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(clip.title).lineLimit(1)
                Text("\(TimeText.format(clip.duration))・\(Self.format(sizes[clip.id] ?? 0))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            if working == clip.id {
                ProgressView()
            } else {
                Menu {
                    if !clip.fileName.hasSuffix(".m4a") {
                        Button {
                            Task { await shrink(clip.id) }
                        } label: {
                            Label("720p に縮める", systemImage: "arrow.down.right.and.arrow.up.left")
                        }
                        Button {
                            confirming = .audioOnly(clip.id)
                        } label: {
                            Label("音声だけ残す", systemImage: "waveform")
                        }
                    }
                    Button(role: .destructive) {
                        confirming = .removeVideo(clip.id)
                    } label: {
                        Label("動画ファイルを消す", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .disabled(isBusy)
            }
        }
    }

    private func refresh() {
        var result: [UUID: Int64] = [:]
        for clip in store.clips {
            result[clip.id] = EnglishStore.fileSize(of: clip)
        }
        sizes = result
        voiceBytes = VoiceCache.totalBytes
    }

    /// 1本を 720p に縮める。縮めた量を返す
    @discardableResult
    private func shrink(_ id: UUID, showsMessage: Bool = true) async -> Int64 {
        guard let clip = store.clip(id: id), clip.hasVideo else { return 0 }
        let before = EnglishStore.fileSize(of: clip)
        working = id
        workingText = "「\(clip.title)」を 720p に縮めています…"
        defer { working = nil }
        do {
            let smaller = try await VideoShrinker.shrinkTo720p(EnglishStore.fileURL(for: clip))
            let after = VideoShrinker.size(of: smaller)
            store.replaceFile(of: id, with: smaller)
            refresh()
            if showsMessage { message = "\(Self.format(before)) → \(Self.format(after)) になりました。" }
            return before - after
        } catch {
            if showsMessage { message = error.localizedDescription }
            return 0
        }
    }

    private func shrinkAll() async {
        isBulkRunning = true
        defer { isBulkRunning = false }
        var saved: Int64 = 0
        for clip in clipsBySize where !clip.fileName.hasSuffix(".m4a") {
            saved += await shrink(clip.id, showsMessage: false)
        }
        message = "合計 \(Self.format(saved)) 減らしました。"
    }

    private func keepAudioOnly(_ id: UUID) async {
        guard let clip = store.clip(id: id), clip.hasVideo else { return }
        let before = EnglishStore.fileSize(of: clip)
        working = id
        workingText = "「\(clip.title)」の音声を取り出しています…"
        defer { working = nil }
        do {
            let audio = try await VideoShrinker.extractAudio(EnglishStore.fileURL(for: clip))
            let after = VideoShrinker.size(of: audio)
            store.replaceFile(of: id, with: audio)
            refresh()
            message = "\(Self.format(before)) → \(Self.format(after)) になりました。"
        } catch {
            message = error.localizedDescription
        }
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
