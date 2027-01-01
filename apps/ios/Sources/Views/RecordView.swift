import SwiftUI
import UIKit

/// 2.0 一键录音台：暖纸画布（深色暖炭黑）；
/// 上方实时滚动转写文字区为视觉重心，中部真实动态声波 + ≥48pt 等宽计时器，
/// 底部三键清晰分开：左「取消（二次确认）」· 中「暂停/继续」· 右朱红实心「完成」。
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
    @Environment(\.colorScheme) private var scheme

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

            // 上方：实时滚动转写文字区（核心视觉重心）
            LiveTranscriptArea(
                committedWords: session.committedWords,
                partialWords: session.partialWords,
                isPreparing: session.isPreparing,
                isRecording: session.isRecording,
                followsLatest: $followsLatest
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 12)

            // 中部：真实动态声波 + ≥48pt 大号等宽计时器
            VStack(spacing: 10) {
                LiveLevelWaveformView(
                    levels: session.levelHistory,
                    isActive: session.isCapturingAudio
                )
                .frame(height: 54)
                .padding(.horizontal, 24)

                Text(session.formattedElapsed)
                    .font(.system(size: 52, weight: .light).monospacedDigit())
                    .foregroundStyle(TSTheme.inkPrimary)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .accessibilityLabel("录音时长 \(session.formattedElapsed)")

                statusSubline
            }
            .padding(.top, 14)

            // 底部三键：左「取消」· 中「暂停/继续」· 右朱红实心「完成」
            controlDeck
                .padding(.top, 22)
                .padding(.bottom, 26)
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
        .confirmationDialog("取消并丢弃这段录音？", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("丢弃录音", role: .destructive) {
                Task { await session.discard() }
            }
            Button("继续录音", role: .cancel) {}
        } message: {
            Text("当前录音和已识别的文字都会被删除，且无法恢复。")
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

            HStack(spacing: 7) {
                Circle()
                    .fill(session.isCapturingAudio ? TSTheme.record : TSTheme.inkTertiary)
                    .frame(width: 7, height: 7)
                Text(session.statusText)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(TSTheme.inkPrimary)
                if !modelManager.installedLanguages.isEmpty {
                    Text("·")
                        .foregroundStyle(TSTheme.inkTertiary)
                    languageMenu
                }
            }

            Spacer()

            optionsMenu
        }
    }

    private var languageMenu: some View {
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
            HStack(spacing: 3) {
                Text(ModelCatalog.languageLabel(for: modelManager.selectedLanguageCode))
                    .font(.subheadline)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(TSTheme.inkSecondary)
        }
        .disabled(session.isRecording || session.isFinishing)
        .accessibilityLabel("转写语言")
    }

    private var optionsMenu: some View {
        Menu {
            if modelManager.activeLLMModel != nil {
                Toggle("结束后自动 AI 整理", isOn: $modelManager.autoCorrectionEnabled)

                Section("整理风格") {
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
                    Label("下载本地 AI 整理模型…", systemImage: "arrow.down.circle")
                }
            }

            Divider()

            Button {
                showToolsSheet = true
            } label: {
                Label("词库与提示词…", systemImage: "character.book.closed")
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

    @ViewBuilder
    private var statusSubline: some View {
        if modelManager.activeLLMModel != nil && session.isRecording {
            Text(modelManager.autoCorrectionEnabled ? "录完自动整理：\(activeCorrectionLabel)" : "自动整理已关")
                .font(.caption)
                .foregroundStyle(TSTheme.inkTertiary)
                .lineLimit(1)
        } else {
            Text("纯本地识别 · 下滑可后台继续")
                .font(.caption)
                .foregroundStyle(TSTheme.inkTertiary)
                .lineLimit(1)
        }
    }

    // MARK: - Bottom 3-Button Deck

    private var controlDeck: some View {
        HStack(alignment: .center, spacing: 0) {
            // 左：取消（二次确认防误丢）
            deckSecondaryButton(
                systemImage: "xmark",
                title: "取消",
                tint: TSTheme.inkSecondary,
                enabled: session.isRecording || session.isPreparing
            ) {
                TSHaptics.impact(.light)
                if session.isPreparing {
                    Task { await session.discard() }
                } else {
                    confirmDiscard = true
                }
            }

            Spacer(minLength: 16)

            // 中：暂停 / 继续
            deckSecondaryButton(
                systemImage: session.isUserPaused ? "play.fill" : "pause.fill",
                title: session.isUserPaused ? "继续" : "暂停",
                tint: TSTheme.inkPrimary,
                enabled: session.isRecording
            ) {
                TSHaptics.impact(.light)
                session.togglePause()
            }

            Spacer(minLength: 16)

            // 右：朱红实心「完成」
            Button {
                TSHaptics.impact(.medium)
                Task { await session.stopAndSave() }
            } label: {
                VStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(TSTheme.record)
                            .frame(width: 64, height: 64)
                            .shadow(
                                color: scheme == .dark ? .clear : TSTheme.record.opacity(0.32),
                                radius: 12,
                                x: 0,
                                y: 5
                            )

                        if session.isPreparing || session.isFinishing {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "checkmark")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 68, height: 68)
                    .contentShape(Circle())

                    Text("完成")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TSTheme.record)
                }
                .frame(width: 76)
            }
            .buttonStyle(RecordPressStyle())
            .disabled(!session.isRecording)
            .opacity(session.isRecording ? 1 : 0.45)
            .accessibilityLabel("完成并保存录音")
        }
        .padding(.horizontal, 36)
    }

    private func deckSecondaryButton(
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
                    .background(TSTheme.surface, in: Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(TSTheme.separator.opacity(0.75), lineWidth: 0.5)
                    )
                    .frame(width: 68, height: 68)

                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(TSTheme.inkSecondary)
            }
            .frame(width: 76)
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
                dragOffset = value.translation.height * 0.65
            }
            .onEnded { value in
                if value.translation.height > 110 {
                    TSHaptics.impact(.light)
                    dragOffset = 0
                    session.minimize()
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        dragOffset = 0
                    }
                }
            }
    }
}

private struct RecordPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - 真实实时波形

private struct LiveLevelWaveformView: View {
    let levels: [Float]
    let isActive: Bool

    var body: some View {
        Canvas { context, size in
            let barWidth: CGFloat = 3
            let spacing: CGFloat = 3.5
            let step = barWidth + spacing
            let capacity = max(1, Int(size.width / step))
            let midY = size.height / 2
            let maxBarHeight = size.height - 6
            let tail = Array(levels.suffix(capacity))
            let leadingEmpty = max(0, capacity - tail.count)

            let activeColor = TSTheme.record
            let mutedColor = TSTheme.inkQuaternary

            for index in 0..<capacity {
                let x = CGFloat(index) * step + (size.width - CGFloat(capacity) * step + spacing) / 2
                let level: CGFloat
                let hasSample: Bool
                if index < leadingEmpty {
                    level = 0.05
                    hasSample = false
                } else {
                    level = CGFloat(tail[index - leadingEmpty])
                    hasSample = true
                }
                let shaped = pow(max(0.04, min(1, level)), 0.72)
                let height = max(4, shaped * maxBarHeight)
                let rect = CGRect(x: x, y: midY - height / 2, width: barWidth, height: height)
                let path = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                let opacity: Double
                if !hasSample {
                    opacity = 0.35
                } else if isActive {
                    opacity = 0.45 + 0.55 * Double(shaped)
                } else {
                    opacity = 0.35
                }
                context.fill(path, with: .color((isActive && hasSample ? activeColor : mutedColor).opacity(opacity)))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 实时转写文字区

private struct LiveTranscriptArea: View {
    let committedWords: [TimedWord]
    let partialWords: [TimedWord]
    let isPreparing: Bool
    let isRecording: Bool
    @Binding var followsLatest: Bool

    private var hasText: Bool {
        !committedWords.isEmpty || !partialWords.isEmpty
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if hasText {
                        transcriptText
                            .font(.system(size: 19, weight: .regular))
                            .lineSpacing(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(isPreparing ? "正在准备麦克风，请稍候…" : (isRecording ? "正在聆听，请直接说话…" : "准备就绪"))
                                .font(.system(size: 19, weight: .regular))
                                .foregroundStyle(TSTheme.inkTertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 12)
                    }
                    Color.clear.frame(height: 16).id("bottom")
                }
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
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
