import SwiftUI
import UIKit

/// 一键录音台：由首页底部录音键直接开始录音后全屏呈现。
/// 录音状态全部来自 App 级 `RecordingSessionController`，下拉最小化后录音继续。
struct RecordView: View {
    @Bindable var session: RecordingSessionController
    @Bindable var modelManager: ModelManager
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    @Bindable var entitlementManager: EntitlementManager
    let openModels: () -> Void

    @State private var showToolsSheet = false
    @State private var showPaywall = false
    @State private var paywallFeature: ProFeature?
    @State private var confirmDiscard = false
    @State private var dragOffset: CGFloat = 0
    @State private var followsLatest = true
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeCustomPrompt: CustomPrompt? {
        guard entitlementManager.isPro, let id = modelManager.selectedCustomPromptID else { return nil }
        return promptStore.prompt(id: id)
    }

    private var activeCorrectionLabel: String {
        activeCustomPrompt?.name ?? modelManager.defaultCorrectionMode.titleZH
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 12)
                .padding(.top, 6)

            statusLine
                .padding(.top, 18)

            Text(session.formattedElapsed)
                .font(.system(size: 64, weight: .light).monospacedDigit())
                .foregroundStyle(TSTheme.inkPrimary)
                .contentTransition(reduceMotion ? .identity : .numericText())
                .padding(.top, 4)
                .accessibilityLabel("录音时长 \(session.formattedElapsed)")

            LiveLevelWaveformView(
                levels: session.levelHistory,
                isActive: session.isCapturingAudio
            )
            .frame(height: 72)
            .padding(.horizontal, 20)
            .padding(.top, 18)

            LiveTranscriptArea(
                committedWords: session.committedWords,
                partialWords: session.partialWords,
                isRecording: session.isRecording,
                followsLatest: $followsLatest
            )
            .padding(.horizontal, 24)
            .padding(.top, 20)

            controlDeck
                .padding(.top, 12)
                .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TSTheme.canvas.ignoresSafeArea())
        .offset(y: max(0, dragOffset))
        .gesture(minimizeDrag)
        .sheet(isPresented: $showToolsSheet) {
            NavigationStack {
                VocabularyAndPromptsView(
                    vocabularyStore: vocabularyStore,
                    promptStore: promptStore,
                    entitlementManager: entitlementManager,
                    initialTab: .vocabulary,
                    isPresentedInSheet: true
                )
            }
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(
                entitlementManager: entitlementManager,
                highlightFeature: paywallFeature
            )
        }
        .alert("提示", isPresented: Binding(get: { session.errorMessage != nil }, set: { if !$0 { session.errorMessage = nil } })) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(session.errorMessage ?? "")
        }
        .confirmationDialog("丢弃这段录音？", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("丢弃录音", role: .destructive) {
                Task { await session.discard() }
            }
            Button("继续录音", role: .cancel) {}
        } message: {
            Text("录音和已识别的文字都会被删除，且无法恢复。")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                session.handleSceneBecameActive()
            }
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                TSHaptics.impact(.light)
                session.minimize()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("最小化录音")

            Spacer()

            languageMenu

            Spacer()

            optionsMenu
        }
    }

    @ViewBuilder
    private var languageMenu: some View {
        if !modelManager.installedLanguages.isEmpty {
            Menu {
                ForEach(modelManager.installedLanguages, id: \.self) { code in
                    Button {
                        modelManager.selectedLanguageCode = code
                    } label: {
                        if code == modelManager.selectedLanguageCode {
                            Label(ModelCatalog.languageLabel(for: code), systemImage: "checkmark")
                        } else {
                            Text(ModelCatalog.languageLabel(for: code))
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(ModelCatalog.languageLabel(for: modelManager.selectedLanguageCode))
                        .font(.subheadline.weight(.medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(TSTheme.inkSecondary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(session.isRecording || session.isFinishing)
            .accessibilityLabel("转写语言")
        }
    }

    private var optionsMenu: some View {
        Menu {
            if modelManager.activeLLMModel != nil {
                Toggle("结束后自动 AI 修正", isOn: $modelManager.autoCorrectionEnabled)

                Section("修正风格") {
                    ForEach(CorrectionMode.allCases) { mode in
                        Button {
                            modelManager.defaultCorrectionMode = mode
                            modelManager.selectedCustomPromptID = nil
                        } label: {
                            if activeCustomPrompt == nil && modelManager.defaultCorrectionMode == mode {
                                Label(mode.titleZH, systemImage: "checkmark")
                            } else {
                                Label(mode.titleZH, systemImage: mode.systemImage)
                            }
                        }
                    }
                }

                if !promptStore.prompts.isEmpty {
                    Section(entitlementManager.isPro ? "自定义提示词" : "自定义提示词 (Pro)") {
                        ForEach(promptStore.prompts) { item in
                            Button {
                                if entitlementManager.isPro {
                                    modelManager.selectedCustomPromptID = item.id
                                } else {
                                    paywallFeature = .customPrompts
                                    showPaywall = true
                                }
                            } label: {
                                if activeCustomPrompt?.id == item.id {
                                    Label(item.name, systemImage: "checkmark")
                                } else {
                                    Label(item.name, systemImage: item.systemImage)
                                }
                            }
                        }
                    }
                }
            } else {
                Button {
                    session.minimize()
                    openModels()
                } label: {
                    Label("下载本地 AI 模型…", systemImage: "arrow.down.circle")
                }
            }

            Divider()

            Button {
                showToolsSheet = true
            } label: {
                Label("词库与提示词…", systemImage: "character.book.closed")
            }

            if session.isRecording {
                Divider()
                Button(role: .destructive) {
                    confirmDiscard = true
                } label: {
                    Label("丢弃录音", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(TSTheme.inkPrimary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("录音选项")
    }

    // MARK: - Status

    private var statusLine: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 8, height: 8)
            Text(session.statusText)
                .font(.footnote.weight(.medium))
                .foregroundStyle(TSTheme.inkSecondary)
            if modelManager.activeLLMModel != nil && session.isRecording {
                Text("·")
                    .foregroundStyle(TSTheme.inkTertiary)
                Text(modelManager.autoCorrectionEnabled ? "结束后自动修正：\(activeCorrectionLabel)" : "自动修正已关")
                    .font(.footnote)
                    .foregroundStyle(TSTheme.inkTertiary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var statusDotColor: Color {
        if session.isCapturingAudio { return TSTheme.recordRed }
        return TSTheme.inkTertiary
    }

    // MARK: - Controls

    private var controlDeck: some View {
        HStack(alignment: .top, spacing: 0) {
            sideButton(
                systemImage: session.isUserPaused ? "play.fill" : "pause.fill",
                title: session.isUserPaused ? "继续" : "暂停",
                tint: TSTheme.inkPrimary,
                enabled: session.isRecording
            ) {
                TSHaptics.impact(.light)
                session.togglePause()
            }

            Spacer(minLength: 12)

            Button {
                TSHaptics.impact(.medium)
                Task { await session.stopAndSave() }
            } label: {
                VStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .strokeBorder(TSTheme.recordRed.opacity(0.35), lineWidth: 3)
                            .frame(width: 84, height: 84)
                        if session.isPreparing || session.isFinishing {
                            ProgressView()
                                .tint(TSTheme.recordRed)
                        } else {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(TSTheme.recordRed)
                                .frame(width: 30, height: 30)
                        }
                    }
                    .frame(width: 88, height: 88)
                    .contentShape(Circle())
                    Text("停止")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(TSTheme.inkSecondary)
                }
            }
            .buttonStyle(RecordPressStyle())
            .disabled(!session.isRecording)
            .accessibilityLabel("停止并保存")

            Spacer(minLength: 12)

            sideButton(
                systemImage: "trash",
                title: "丢弃",
                tint: TSTheme.inkSecondary,
                enabled: session.isRecording
            ) {
                TSHaptics.impact(.light)
                confirmDiscard = true
            }
        }
        .padding(.horizontal, 36)
    }

    private func sideButton(
        systemImage: String,
        title: String,
        tint: Color,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 56, height: 56)
                    .background(TSTheme.surfaceSecondary, in: Circle())
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(TSTheme.inkSecondary)
            }
            .frame(width: 72)
            .padding(.top, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(RecordPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(title)
    }

    private var minimizeDrag: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard value.translation.height > 0, abs(value.translation.height) > abs(value.translation.width) else { return }
                dragOffset = value.translation.height * 0.6
            }
            .onEnded { value in
                let shouldMinimize = value.translation.height > 120 || value.predictedEndTranslation.height > 260
                if shouldMinimize && session.isActive {
                    TSHaptics.impact(.light)
                    session.minimize()
                }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    dragOffset = 0
                }
            }
    }
}

private struct RecordPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 实时电平声波（最新在右，向左滚动）

struct LiveLevelWaveformView: View {
    /// 0...1，末尾为最新
    let levels: [Float]
    let isActive: Bool

    var body: some View {
        Canvas { ctx, size in
            let barWidth: CGFloat = 3
            let gap: CGFloat = 2.5
            let capacity = max(1, Int((size.width + gap) / (barWidth + gap)))
            let visible = Array(levels.suffix(capacity))
            let midY = size.height / 2
            let color = isActive ? TSTheme.recordRed : TSTheme.inkTertiary

            var base = Path()
            base.move(to: CGPoint(x: 0, y: midY))
            base.addLine(to: CGPoint(x: size.width, y: midY))
            ctx.stroke(base, with: .color(TSTheme.border), lineWidth: 0.5)

            let startX = size.width - CGFloat(visible.count) * (barWidth + gap) + gap
            for (i, lv) in visible.enumerated() {
                let amp = CGFloat(min(1, max(0.04, lv)))
                let h = max(3, amp * size.height)
                let x = startX + CGFloat(i) * (barWidth + gap)
                let rect = CGRect(x: x, y: midY - h / 2, width: barWidth, height: h)
                let age = Double(visible.count - 1 - i) / Double(max(1, visible.count - 1))
                ctx.fill(
                    Path(roundedRect: rect, cornerRadius: barWidth / 2),
                    with: .color(color.opacity(1 - 0.55 * age))
                )
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 实时字幕

private struct LiveTranscriptArea: View {
    let committedWords: [TimedWord]
    let partialWords: [TimedWord]
    let isRecording: Bool
    @Binding var followsLatest: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if committedWords.isEmpty && partialWords.isEmpty {
                        Text(isRecording ? "正在聆听，请开始说话…" : "正在准备…")
                            .font(.system(size: 18))
                            .foregroundStyle(TSTheme.inkTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        transcriptText
                            .font(.system(size: 18))
                            .lineSpacing(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.vertical, 8)
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.08),
                        .init(color: .black, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 12).onChanged { value in
                    if value.translation.height > 8 { followsLatest = false }
                }
            )
            .onChange(of: committedWords.count) { _, _ in
                guard followsLatest else { return }
                withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: partialWords.count) { _, _ in
                guard followsLatest else { return }
                withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !followsLatest {
                    Button {
                        followsLatest = true
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    } label: {
                        Label("回到最新", systemImage: "arrow.down")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(TSTheme.inkPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                }
            }
        }
    }

    private var transcriptText: Text {
        let committedStr = WordAssembler.assembleText(from: committedWords)
        let partialStr = WordAssembler.assembleText(from: partialWords)
        if committedStr.isEmpty {
            return Text(partialStr).foregroundColor(TSTheme.inkTertiary)
        } else if partialStr.isEmpty {
            return Text(committedStr).foregroundColor(TSTheme.inkPrimary)
        } else {
            return Text(committedStr).foregroundColor(TSTheme.inkPrimary)
                + Text(" ")
                + Text(partialStr).foregroundColor(TSTheme.inkTertiary)
        }
    }
}
