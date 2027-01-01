import SwiftUI

/// 真实音频波形播放进度条。
///
/// - `samples`：0...1 的真实振幅（来自 `AudioWaveformExtractor.waveform(for:)`）。为空时显示平静的水平细线，绝不显示假波形。
/// - 点击直接跳转；拖拽时只预览（进度线 + 时间气泡跟随手指），松手才调用 `onSeek`。
/// - 手指上滑超过 60pt 进入精细微调（水平位移按 1/4 缩放）；跨过整分钟触发 `TSHaptics.select()`。
struct RealAudioWaveformView: View {
    let samples: [Float]
    let currentTime: TimeInterval
    let duration: TimeInterval
    let onSeek: (TimeInterval) -> Void
    var compact: Bool = false
    var mini: Bool = false

    @State private var dragTime: TimeInterval? = nil
    @State private var isDragging = false
    @State private var fineMode = false
    @State private var dragStartTime: TimeInterval = 0
    @State private var lastMinuteMark: Int = -1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var barWidth: CGFloat { mini ? 2 : (compact ? 2 : 2.5) }
    private var gap: CGFloat { mini ? 1.5 : (compact ? 1.5 : 1.75) }
    private var waveHeight: CGFloat { mini ? 24 : (compact ? 28 : 44) }
    /// 进度线上下超出波形的长度。
    private var lineOverhang: CGFloat { mini ? 2.5 : (compact ? 3 : 4) }
    private var verticalInset: CGFloat { mini ? lineOverhang + 2 : lineOverhang + 3 }

    init(
        samples: [Float],
        currentTime: TimeInterval,
        duration: TimeInterval,
        onSeek: @escaping (TimeInterval) -> Void,
        compact: Bool = false,
        mini: Bool = false
    ) {
        self.samples = samples
        self.currentTime = currentTime
        self.duration = duration
        self.onSeek = onSeek
        self.compact = compact
        self.mini = mini
    }

    private var hasSamples: Bool { !samples.isEmpty }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let displayTime = dragTime ?? currentTime
            let progress = duration > 0 ? min(1, max(0, displayTime / duration)) : 0
            let count = barCount(for: width)
            let bars = hasSamples ? downsample(samples, to: count) : []

            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    draw(ctx: ctx, size: size, bars: bars, count: count, progress: progress)
                }
                .animation(reduceMotion ? nil : .easeIn(duration: 0.2), value: hasSamples)

                if isDragging, let t = dragTime {
                    timeBubble(time: t)
                        .position(x: bubbleX(progress: progress, width: width), y: (mini || compact) ? -18 : -22)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .padding(.vertical, verticalInset)
            .contentShape(Rectangle())
            .simultaneousGesture(tapGesture(width: width))
            .simultaneousGesture(scrubGesture(width: width))
        }
        .frame(height: waveHeight + 2 * verticalInset)
        .accessibilityElement()
        .accessibilityLabel("播放进度")
        .accessibilityValue("已播放 \(clock(currentTime))，共 \(clock(duration))")
        .accessibilityAdjustableAction { direction in
            guard duration > 0 else { return }
            let step: TimeInterval = 5
            let t = direction == .increment ? min(duration, currentTime + step) : max(0, currentTime - step)
            onSeek(t)
        }
    }

    // MARK: 绘制

    private func draw(ctx: GraphicsContext, size: CGSize, bars: [Float], count: Int, progress: Double) {
        let midY = size.height / 2
        let n = max(1, count)
        let step = size.width / CGFloat(n)
        let w = min(barWidth, max(1, step - gap))

        for i in 0..<n {
            let played = (Double(i) + 0.5) / Double(n) <= progress
            let rect: CGRect
            let color: Color
            if bars.isEmpty {
                // 加载中 / 无波形数据：克制的平静水平细线（绝不伪造波形）
                rect = CGRect(x: CGFloat(i) * step + (step - w) / 2, y: midY - 1.5, width: w, height: 3)
                color = played ? TSTheme.inkTertiary : TSTheme.inkQuaternary.opacity(0.55)
            } else {
                let rawAmp = CGFloat(min(1, max(0, bars[i])))
                // 轻度视觉压缩，让安静录音也能看出真实的起伏层次，同时保留真实峰值
                let shaped = rawAmp > 0 ? pow(rawAmp, 0.78) : 0
                let h = max(3.5, shaped * size.height)
                rect = CGRect(x: CGFloat(i) * step + (step - w) / 2, y: midY - h / 2, width: w, height: h)
                color = played ? TSTheme.inkPrimary : TSTheme.inkQuaternary
            }
            ctx.fill(Path(roundedRect: rect, cornerRadius: w / 2), with: .color(color))
        }

        // 进度线：1.5pt 朱红竖线，非迷你/紧凑模式顶端带 5pt 圆点
        let px = min(max(0.75, CGFloat(progress) * size.width), max(0.75, size.width - 0.75))
        var line = Path()
        line.move(to: CGPoint(x: px, y: -lineOverhang))
        line.addLine(to: CGPoint(x: px, y: size.height + lineOverhang))
        ctx.stroke(line, with: .color(TSTheme.record), lineWidth: 1.5)
        if !compact && !mini {
            ctx.fill(Path(ellipseIn: CGRect(x: px - 2.5, y: -lineOverhang - 2.5, width: 5, height: 5)), with: .color(TSTheme.record))
        }
    }

    // MARK: 手势

    private func tapGesture(width: CGFloat) -> some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                guard duration > 0, width > 0, !isDragging else { return }
                let t = Double(min(1, max(0, value.location.x / width))) * duration
                onSeek(t)
            }
    }

    private func scrubGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard duration > 0, width > 0 else { return }
                // 以纵向为主的拖动交给外层滚动视图
                if !isDragging {
                    guard abs(value.translation.width) >= abs(value.translation.height) else { return }
                    isDragging = true
                    TSHaptics.impact(.light)
                    dragStartTime = Double(min(1, max(0, value.startLocation.x / width))) * duration
                    lastMinuteMark = Int(dragStartTime / 60)
                    dragTime = dragStartTime
                }
                let fine = value.translation.height < -60
                if fine != fineMode {
                    fineMode = fine
                    TSHaptics.impact(.light)
                }
                let dx = Double(value.translation.width / width) * duration * (fine ? 0.25 : 1)
                let t = min(duration, max(0, dragStartTime + dx))
                let minute = Int(t / 60)
                if minute != lastMinuteMark {
                    lastMinuteMark = minute
                    TSHaptics.select()
                }
                if (t == 0 && dragTime != 0) || (t == duration && dragTime != duration) {
                    TSHaptics.impact(.rigid)
                }
                // 拖拽中只预览，不调用 onSeek
                if reduceMotion {
                    dragTime = t
                } else {
                    withAnimation(.easeOut(duration: 0.12)) { dragTime = t }
                }
            }
            .onEnded { _ in
                defer {
                    isDragging = false
                    fineMode = false
                }
                guard isDragging, let t = dragTime else {
                    dragTime = nil
                    return
                }
                onSeek(min(duration, max(0, t)))
                if reduceMotion {
                    dragTime = nil
                } else {
                    withAnimation(.easeOut(duration: 0.15)) { dragTime = nil }
                }
            }
    }

    // MARK: 气泡

    private func timeBubble(time: TimeInterval) -> some View {
        VStack(spacing: 1) {
            Text(preciseClock(time))
                .font(.system(size: (mini || compact) ? 12 : 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(TSTheme.inkPrimary)
            if fineMode {
                Text("精细调整")
                    .font(.system(size: 10))
                    .foregroundStyle(TSTheme.inkTertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(TSTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(TSTheme.separator, lineWidth: 0.5))
        .tsFloatingShadow()
        .fixedSize()
        .allowsHitTesting(false)
    }

    private func bubbleX(progress: Double, width: CGFloat) -> CGFloat {
        let half: CGFloat = 36
        guard width > half * 2 else { return width / 2 }
        return min(max(half, CGFloat(progress) * width), width - half)
    }

    // MARK: 数据

    private func barCount(for width: CGFloat) -> Int {
        let n = Int((width + gap) / (barWidth + gap))
        if mini {
            return min(68, max(36, n))
        }
        return min(80, max(64, n))
    }

    /// 区间取最大值降采样，保留峰值。
    private func downsample(_ src: [Float], to n: Int) -> [Float] {
        guard !src.isEmpty, n > 0 else { return [] }
        if src.count == n { return src }
        return (0..<n).map { i in
            let lo = min(src.count - 1, i * src.count / n)
            let hi = max(lo + 1, min(src.count, (i + 1) * src.count / n))
            return src[lo..<hi].max() ?? 0
        }
    }

    private func clock(_ t: TimeInterval) -> String {
        let s = Int(max(0, t.isFinite ? t : 0).rounded())
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// 拖拽气泡显示到 0.1 秒，便于精细定位。
    private func preciseClock(_ t: TimeInterval) -> String {
        let safe = max(0, t.isFinite ? t : 0)
        let tenths = Int((safe * 10).rounded())
        let s = tenths / 10
        let d = tenths % 10
        let base = s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
        return "\(base).\(d)"
    }
}
