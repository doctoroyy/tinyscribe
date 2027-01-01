import SwiftUI

// MARK: - Bottom Mini Real-Waveform Player Bar (Isolated Leaf View)

/// Isolated leaf view that observes `playback.currentTime`, `playback.isPlaying`, and
/// `playback.playbackRate` so high-frequency ticks never re-render `TranscriptDetailView`
/// or its `ScrollView`. Height ~52pt.
struct MiniAudioWaveformPlayerBar: View {
    let playback: AudioPlaybackService
    let audioURL: URL?
    let fallbackDuration: Double

    /// Real amplitude samples extracted via `AudioWaveformExtractor.waveform(for:)`.
    @State private var waveformSamples: [Float] = []

    private let cycleRates: [Float] = [1.0, 1.5, 2.0]

    private func nextRate(after current: Float) -> Float {
        if let idx = cycleRates.firstIndex(where: { abs($0 - current) < 0.05 }) {
            return cycleRates[(idx + 1) % cycleRates.count]
        }
        return 1.0
    }

    private func formatRate(_ rate: Float) -> String {
        if abs(rate - 1.0) < 0.05 { return "1×" }
        if abs(rate - 1.5) < 0.05 { return "1.5×" }
        if abs(rate - 2.0) < 0.05 { return "2×" }
        return String(format: "%.2g×", rate)
    }

    var body: some View {
        let effectiveDuration = max(1, playback.duration > 0 ? playback.duration : fallbackDuration)

        HStack(spacing: 10) {
            Button {
                TSHaptics.impact(.light)
                playback.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(TSTheme.inkPrimary)
                        .frame(width: 36, height: 36)
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(TSTheme.surface)
                        .offset(x: playback.isPlaying ? 0 : 1)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playback.isPlaying ? "暂停播放" : "开始播放")

            RealAudioWaveformView(
                samples: waveformSamples,
                currentTime: playback.currentTime,
                duration: effectiveDuration,
                onSeek: { time in
                    playback.seek(to: min(effectiveDuration, max(0, time)), autoPlay: playback.isPlaying)
                },
                compact: true,
                mini: true
            )

            Button {
                TSHaptics.impact(.light)
                playback.playbackRate = nextRate(after: playback.playbackRate)
            } label: {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(formatRate(playback.playbackRate))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(TSTheme.inkPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(TSTheme.fill, in: Capsule())

                    Text(TranscriptExporter.formatClock(playback.currentTime))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(TSTheme.inkTertiary)
                }
                .frame(minWidth: 46, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换播放倍速，当前 \(formatRate(playback.playbackRate))")
            .accessibilityHint("轻点在 1 倍、1.5 倍、2 倍之间切换")
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .task(id: audioURL) {
            guard let audioURL else {
                waveformSamples = []
                return
            }
            let samples = await AudioWaveformExtractor.waveform(for: audioURL)
            guard !Task.isCancelled else { return }
            waveformSamples = samples
        }
    }
}

// MARK: - Restrained 36pt Background AI Status Strip

/// Compact 36pt strip displayed directly beneath the segmented control while local AI correction
/// or summary generation is running. Never pushes body text off the first screen, never exposes
/// engine jargon, and wires its "跳过" button to cancel both local and background tasks.
struct BackgroundAIStatusStrip: View {
    let correctionService: TranscriptCorrectionService
    let onSkip: () -> Void

    private var statusTitle: String {
        if correctionService.isDeferredUntilForeground {
            return "原文已保存 · 回到前台后继续 AI 整理"
        }
        if correctionService.isSummarizing {
            return "正在生成摘要与待办…"
        }
        return "原文已保存可先复制 · AI 整理中…"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.mini)
                    .tint(TSTheme.record)

                Text(statusTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(TSTheme.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                Button {
                    TSHaptics.impact(.light)
                    onSkip()
                } label: {
                    Text("跳过")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(TSTheme.record)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("跳过 AI 整理")
            }
            .padding(.horizontal, 12)
            .frame(height: 34)

            GeometryReader { geo in
                let clamped = min(1, max(0.06, correctionService.progress))
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(TSTheme.separator.opacity(0.4))
                    Rectangle()
                        .fill(TSTheme.record)
                        .frame(width: geo.size.width * clamped)
                        .animation(.easeOut(duration: 0.25), value: clamped)
                }
            }
            .frame(height: 2)
        }
        .frame(height: 36)
        .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(TSTheme.separator.opacity(0.7), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Bottom 4-Button Primary Action Toolbar

/// Four one-tap Chinese labeled primary actions fixed at the bottom of the detail screen:
/// 复制 · 换风格 · 编辑 · 分享.
struct DetailActionToolbar: View {
    let isEditing: Bool
    let justCopied: Bool
    let isAIBusy: Bool
    let onCopy: () -> Void
    let onChangeStyle: () -> Void
    let onToggleEdit: () -> Void
    let onShare: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            actionButton(
                title: justCopied ? "已复制" : "复制",
                icon: justCopied ? "checkmark" : "doc.on.doc",
                tint: justCopied ? TSTheme.record : TSTheme.inkPrimary,
                disabled: false,
                action: onCopy
            )

            actionButton(
                title: "换风格",
                icon: "wand.and.stars",
                tint: TSTheme.inkPrimary,
                disabled: isEditing || isAIBusy,
                action: onChangeStyle
            )

            actionButton(
                title: isEditing ? "保存" : "编辑",
                icon: isEditing ? "checkmark.circle.fill" : "pencil",
                tint: isEditing ? TSTheme.record : TSTheme.inkPrimary,
                disabled: false,
                action: onToggleEdit
            )

            actionButton(
                title: "分享",
                icon: "square.and.arrow.up",
                tint: TSTheme.inkPrimary,
                disabled: isEditing,
                action: onShare
            )
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 6)
    }

    private func actionButton(
        title: String,
        icon: String,
        tint: Color,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            TSHaptics.impact(.light)
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(disabled ? TSTheme.inkQuaternary : tint)
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(title)
    }
}

// MARK: - Legacy / Reusable Organization & Speaker Components

struct TranscriptOrganizationCard: View {
    @Binding var record: TranscriptRecord
    let transcriptStore: TranscriptStore
    @State private var showEditor = false

    var body: some View {
        Button {
            TSHaptics.impact(.light)
            showEditor = true
        } label: {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(TSTheme.fill)
                        .frame(width: 36, height: 36)
                    Image(systemName: "folder.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TSTheme.inkSecondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(transcriptStore.folder(id: record.folderID)?.name ?? "未归档")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TSTheme.inkPrimary)

                    if record.tags.isEmpty {
                        Text("点击归档或添加标签")
                            .font(.caption)
                            .foregroundStyle(TSTheme.inkTertiary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(record.tags, id: \.self) { tag in
                                    Text("#\(tag)")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(TSTheme.inkSecondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(TSTheme.fill, in: Capsule())
                                }
                            }
                        }
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(TSTheme.inkTertiary)
            }
            .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 14)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showEditor) {
            TranscriptOrganizationEditor(record: $record, transcriptStore: transcriptStore)
        }
    }
}

private struct TranscriptOrganizationEditor: View {
    @Binding var record: TranscriptRecord
    let transcriptStore: TranscriptStore
    @Environment(\.dismiss) private var dismiss
    @State private var folderID: UUID?
    @State private var tags: [String] = []
    @State private var newTags = ""
    @State private var newFolderName = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section("所属文件夹") {
                    Picker("文件夹", selection: $folderID) {
                        Text("未归档").tag(UUID?.none)
                        ForEach(transcriptStore.folders) { folder in
                            Text(folder.name).tag(Optional(folder.id))
                        }
                    }
                    HStack {
                        TextField("新建文件夹并选择", text: $newFolderName)
                        Button("创建") {
                            if let folder = transcriptStore.createFolder(name: newFolderName) {
                                folderID = folder.id
                                newFolderName = ""
                            }
                        }
                        .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if let error = transcriptStore.organizationError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }

                Section {
                    HStack {
                        TextField("输入标签，用逗号分隔", text: $newTags)
                            .onSubmit { addTags() }
                        Button("添加") { addTags() }
                            .disabled(TranscriptOrganization.parseTags(newTags).isEmpty)
                    }
                    ForEach(tags, id: \.self) { tag in
                        HStack {
                            Label(tag, systemImage: "tag")
                            Spacer()
                            Button(role: .destructive) {
                                tags.removeAll { $0 == tag }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("删除标签 \(tag)")
                        }
                    }
                } header: {
                    Text("标签")
                } footer: {
                    Text("可一次输入多个标签，例如：会议，产品，重要")
                }

                let suggestions = transcriptStore.allTags.filter { existing in
                    !tags.contains { $0.localizedCaseInsensitiveCompare(existing) == .orderedSame }
                }
                if !suggestions.isEmpty {
                    Section("已有标签") {
                        ForEach(suggestions, id: \.self) { tag in
                            Button {
                                tags = TranscriptOrganization.normalizeTags(tags + [tag])
                            } label: {
                                Label(tag, systemImage: "plus.circle")
                            }
                        }
                    }
                }
            }
            .navigationTitle("归档与标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        transcriptStore.organizationError = nil
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        addTags()
                        record.folderID = transcriptStore.folder(id: folderID)?.id
                        record.tags = TranscriptOrganization.normalizeTags(tags)
                        transcriptStore.saveIfPresent(record)
                        transcriptStore.organizationError = nil
                        dismiss()
                    }
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                folderID = transcriptStore.folder(id: record.folderID)?.id
                tags = record.tags
            }
        }
    }

    private func addTags() {
        tags = TranscriptOrganization.normalizeTags(tags + TranscriptOrganization.parseTags(newTags))
        newTags = ""
    }
}

struct SpeakerDiarizationCard: View {
    let record: TranscriptRecord
    let audioAvailable: Bool
    let isRunning: Bool
    let disabled: Bool
    let run: () -> Void
    let cancel: () -> Void
    let clear: () -> Void
    let rename: (String, String) -> Void

    @State private var renaming: TranscriptSpeaker?
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("端侧说话人区分", systemImage: "person.2.wave.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
                Spacer()
                if isRunning {
                    ProgressView().controlSize(.small)
                    Button("取消", role: .cancel) { cancel() }
                        .font(.caption.weight(.semibold))
                } else {
                    Button(record.speakers.isEmpty ? "开始区分" : "重新区分") {
                        TSHaptics.impact(.light)
                        run()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(TSTheme.record, in: Capsule())
                    .disabled(!audioAvailable || record.segments.isEmpty || disabled)
                    .opacity((!audioAvailable || record.segments.isEmpty || disabled) ? 0.45 : 1)
                }
            }

            if record.speakers.isEmpty {
                Text(audioAvailable && !record.segments.isEmpty
                     ? "在本机提取声学特征自动区分说话人，点击任意说话人可一键重命名并同步到所有导出格式。"
                     : "需要保留原始音频及带时间戳的转写分段，才能进行离线说话人区分。")
                    .font(.caption)
                    .foregroundStyle(TSTheme.inkSecondary)
                    .lineSpacing(3)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(record.speakers) { speaker in
                            let tint = SpeakerColors.color(for: speaker.id, in: record)
                            Button {
                                TSHaptics.impact(.light)
                                newName = speaker.label
                                renaming = speaker
                            } label: {
                                HStack(spacing: 6) {
                                    Text(SpeakerColors.initials(for: speaker.label))
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 22, height: 22)
                                        .background(tint, in: Circle())

                                    Text(speaker.label)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(TSTheme.inkPrimary)

                                    Text("\(speaker.segmentCount)段")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(TSTheme.inkSecondary)

                                    Image(systemName: "pencil")
                                        .font(.system(size: 10))
                                        .foregroundStyle(TSTheme.inkTertiary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(TSTheme.fill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(isRunning)
                        }
                    }
                }

                HStack {
                    Text("点击说话人头像即可重命名并整篇同步")
                        .font(.caption2)
                        .foregroundStyle(TSTheme.inkTertiary)
                    Spacer()
                    Button("清除标记", role: .destructive) { clear() }
                        .font(.caption2.weight(.medium))
                        .disabled(isRunning)
                }
            }
        }
        .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 14)
        .alert("重命名说话人", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("说话人名称", text: $newName)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if let speaker = renaming {
                    rename(speaker.id, newName)
                }
                renaming = nil
            }
        } message: {
            Text("整篇转录中该说话人的所有分段都会同步更新。")
        }
    }
}

enum SpeakerColors {
    static func color(for id: String?, in record: TranscriptRecord) -> Color {
        guard let id, let index = record.speakers.firstIndex(where: { $0.id == id }) else {
            return TSTheme.inkTertiary
        }
        return TSTheme.speakerDot(at: index)
    }

    static func initials(for label: String) -> String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "S" }
        if let lastDigit = trimmed.last, lastDigit.isNumber {
            return String(lastDigit)
        }
        return String(trimmed.prefix(1)).uppercased()
    }
}
