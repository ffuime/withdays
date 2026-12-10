import SwiftUI

/// Sending an LRC made on the device to LRCLIB, after showing exactly what will go. Word times go as a Lyricsfile;
/// if LRCLIB turns that down, the same lyrics can be sent with line times only.
struct LirioPublishSheet: View {
    let custom: LirioCustom

    @State private var phase: Phase = .ready
    @State private var lineOnly = false
    @Environment(\.dismiss) private var dismiss

    enum Phase: Equatable {
        case ready
        case sending
        case done
        case failed(String)
    }

    private var lines: [GoLyrics.Line] { custom.lines }
    private var sendsWords: Bool { custom.wordMode && !lineOnly && lines.contains { $0.words != nil } }
    private var plain: String { lines.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n") }
    private var synced: String { GoLyrics.lrc(lines, words: false) }

    /// LRCLIB asks for all of these, and a length of 1 second to an hour.
    private var problem: String? {
        if custom.title.isEmpty { return "曲名がありません。" }
        if custom.artist.isEmpty { return "アーティスト名がありません。" }
        if custom.album.isEmpty { return "アルバム名がありません。LRCLIBにはアルバム名が必要です。" }
        if custom.duration < 1 || custom.duration > 3600 { return "曲の長さが分からないか、1時間を超えています。" }
        return nil
    }

    private var submission: LRCLIB.Submission {
        LRCLIB.Submission(
            trackName: custom.title,
            artistName: custom.artist,
            albumName: custom.album,
            duration: custom.duration.rounded(),
            plainLyrics: plain,
            syncedLyrics: synced,
            lyricsfile: sendsWords
                ? GoLyrics.lyricsfile(lines, title: custom.title, artist: custom.artist, album: custom.album, duration: custom.duration.rounded())
                : nil
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("曲名", value: custom.title)
                    LabeledContent("アーティスト", value: custom.artist)
                    LabeledContent("アルバム", value: custom.album.isEmpty ? "なし" : custom.album)
                    LabeledContent("長さ", value: LirioScrubber.format(custom.duration))
                    LabeledContent("時刻", value: sendsWords ? "単語ごと" : "行ごと")
                } header: {
                    Text("送る内容")
                } footer: {
                    Text("投稿した歌詞は LRCLIB で誰でも見られ、ほかのアプリでも使われます。このアプリからは取り消せません。")
                }
                Section("歌詞（LRC）") {
                    Text(synced)
                        .font(.system(size: 12).monospaced())
                        .textSelection(.enabled)
                        .lineLimit(14)
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.primary)
                    }
                }
                switch phase {
                case .ready:
                    EmptyView()
                case .sending:
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("送信中…（確認用の計算に少し時間がかかります）")
                                .font(.subheadline)
                        }
                    }
                case .done:
                    Section {
                        Label("投稿しました。LRCLIB に反映されるまで少しかかることがあります。", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.primary)
                    }
                case .failed(let message):
                    Section {
                        Label(message, systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.primary)
                        if custom.wordMode && !lineOnly {
                            Button("行ごとの時刻で投稿する") {
                                lineOnly = true
                                send()
                            }
                        }
                    }
                }
            }
            .navigationTitle("LRCLIBに投稿")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    CloseToolbarButton { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if phase != .done {
                        Button("投稿") { send() }
                            .buttonStyle(.glass)
                            .disabled(problem != nil || phase == .sending)
                    }
                }
            }
            .interactiveDismissDisabled(phase == .sending)
        }
        .tint(.white)
    }

    private func send() {
        let submission = submission
        let key = custom.key
        phase = .sending
        Task {
            do {
                try await LRCLIB.publish(submission)
                LRCLIB.forget(key: key)
                phase = .done
            } catch let error as LRCLIB.PublishError {
                phase = .failed(error.message)
            } catch {
                phase = .failed(LRCLIB.PublishError.network.message)
            }
        }
    }
}
