import StoreKit
import SwiftUI

struct PaywallView: View {
    @Bindable var entitlementManager: EntitlementManager
    var highlightFeature: ProFeature? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPlan: PlanChoice = .lifetime

    private enum PlanChoice {
        case lifetime
        case annual
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    heroCard
                    if let highlightFeature {
                        highlightBanner(highlightFeature)
                    }
                    comparisonCard
                    pricingSection
                    actionButtons
                    if entitlementManager.canShowInternalTestingUnlock {
                        internalTestingCard
                    }
                    privacyFooter
                }
                .padding(16)
            }
            .background(TSTheme.canvas.ignoresSafeArea())
            .navigationTitle("升级声记 Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task {
                if !entitlementManager.hasAttemptedProductLoad {
                    await entitlementManager.loadProductsAndEntitlements()
                }
            }
            .alert("提示", isPresented: Binding(
                get: { entitlementManager.lastErrorMessage != nil },
                set: { if !$0 { entitlementManager.lastErrorMessage = nil } }
            )) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(entitlementManager.lastErrorMessage ?? "")
            }
        }
    }

    private var heroCard: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.16))
                    .frame(width: 68, height: 68)
                Image(systemName: "waveform.badge.sparkles")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text("声记 TinyScribe Pro")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Text("一次买断 · 永不上传云端 · 100% 端侧隐私")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.88))
                .multilineTextAlignment(.center)

            HStack(spacing: 8) {
                Label("支持家人共享", systemImage: "person.2.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.18), in: Capsule())

                Label("零云端订阅负担", systemImage: "lock.shield.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.18), in: Capsule())

                if entitlementManager.isPro {
                    Label("已解锁", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(TSTheme.privacyGreen, in: Capsule())
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 18)
        .background(
            RoundedRectangle(cornerRadius: TSTheme.radiusLarge, style: .continuous)
                .fill(TSTheme.aiGradient)
        )
        .shadow(color: TSTheme.aiIndigo.opacity(0.32), radius: 16, x: 0, y: 8)
    }

    private func highlightBanner(_ feature: ProFeature) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.open.fill")
                .foregroundStyle(TSTheme.aiIndigo)
            Text("升级 Pro 即可使用「\(feature.titleZH)」")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TSTheme.inkPrimary)
            Spacer()
        }
        .tsCardStyle(cornerRadius: 14, padding: 14, accentBorder: TSTheme.aiIndigo.opacity(0.35))
    }

    private var comparisonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("功能权益对比")
                    .font(.headline)
                    .foregroundStyle(TSTheme.inkPrimary)
                Spacer()
                Text("免费版")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(TSTheme.inkSecondary)
                    .frame(width: 58, alignment: .center)
                Text("Pro")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(TSTheme.aiIndigo)
                    .frame(width: 58, alignment: .center)
            }

            Divider()

            comparisonRow("无限实时录音与单文件导入", free: "支持", pro: "支持")
            comparisonRow("全文搜索、回放、TXT/MD 导出", free: "支持", pro: "支持")
            comparisonRow("端侧说话人区分与文件夹归档", free: "支持", pro: "支持")
            comparisonRow("端侧本地大模型修正与摘要", free: "3次/天", pro: "无限次")
            comparisonRow("自定义词库与专有名词替换", free: "—", pro: "支持")
            comparisonRow("自定义 AI 修正提示词", free: "—", pro: "支持")
            comparisonRow("SRT / JSON / PDF / DOCX 专业导出", free: "—", pro: "支持")
            comparisonRow("多文件批量队列导入转录", free: "—", pro: "支持")
        }
        .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 16)
    }

    private func comparisonRow(_ title: String, free: String, pro: String) -> some View {
        HStack {
            Text(title)
                .font(.footnote)
                .foregroundStyle(TSTheme.inkPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(free)
                .font(.caption)
                .foregroundStyle(TSTheme.inkTertiary)
                .frame(width: 58, alignment: .center)
            Text(pro)
                .font(.caption.weight(.bold))
                .foregroundStyle(TSTheme.aiIndigo)
                .frame(width: 58, alignment: .center)
        }
    }

    private var pricingSection: some View {
        VStack(spacing: 12) {
            planCard(
                choice: .lifetime,
                title: "终身买断版",
                badge: "最推荐 · 一次付费",
                price: entitlementManager.lifetimeProduct?.displayPrice ?? "¥68 / $29.99",
                subtitle: "一次购买永久有效，支持 Apple 家人共享，无任何续费焦虑",
                featured: true
            )

            planCard(
                choice: .annual,
                title: "按年订阅（可选）",
                badge: "轻量尝鲜",
                price: entitlementManager.annualProduct.map { "\($0.displayPrice)/年" } ?? "¥28/年 · $9.99/年",
                subtitle: "按年解锁全部 Pro 能力，可随时在 App Store 取消",
                featured: false
            )
        }
    }

    private func planCard(
        choice: PlanChoice,
        title: String,
        badge: String,
        price: String,
        subtitle: String,
        featured: Bool
    ) -> some View {
        let isSelected = selectedPlan == choice
        return Button {
            TSHaptics.impact(.light)
            selectedPlan = choice
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? TSTheme.aiIndigo : TSTheme.inkTertiary)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(TSTheme.inkPrimary)
                        TSBadge(text: badge, tint: featured ? TSTheme.aiIndigo : TSTheme.inkSecondary)
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkSecondary)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 8)

                Text(price)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(isSelected ? TSTheme.aiIndigo : TSTheme.inkPrimary)
            }
            .tsCardStyle(
                cornerRadius: TSTheme.radiusMedium,
                padding: 15,
                accentBorder: isSelected ? TSTheme.aiIndigo : nil
            )
        }
        .buttonStyle(.plain)
    }

    private var actionButtons: some View {
        VStack(spacing: 12) {
            if entitlementManager.isPro {
                Button {
                    dismiss()
                } label: {
                    Text("已解锁 Pro · 立即体验")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(TSTheme.privacyGreen, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    TSHaptics.impact(.medium)
                    Task { await triggerSelectedPurchase() }
                } label: {
                    HStack(spacing: 8) {
                        if entitlementManager.isPurchasing {
                            ProgressView().tint(.white)
                        }
                        Text(purchaseButtonTitle)
                            .font(.headline)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(TSTheme.aiGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: TSTheme.aiIndigo.opacity(0.30), radius: 12, x: 0, y: 6)
                }
                .buttonStyle(.plain)
                .disabled(entitlementManager.isPurchasing)
            }

            Button {
                Task { await entitlementManager.restorePurchases() }
            } label: {
                Text("恢复购买")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(TSTheme.inkSecondary)
            }
            .disabled(entitlementManager.isPurchasing)
        }
    }

    private var purchaseButtonTitle: String {
        switch selectedPlan {
        case .lifetime:
            if let p = entitlementManager.lifetimeProduct {
                return "立即买断 Pro（\(p.displayPrice)）"
            }
            return "立即买断 Pro（¥68 / $29.99）"
        case .annual:
            if let p = entitlementManager.annualProduct {
                return "按年解锁 Pro（\(p.displayPrice)/年）"
            }
            return "按年解锁 Pro（¥28/年 · $9.99/年）"
        }
    }

    private func triggerSelectedPurchase() async {
        let targetProduct: Product? = (selectedPlan == .lifetime)
            ? entitlementManager.lifetimeProduct
            : entitlementManager.annualProduct

        if let product = targetProduct {
            let ok = await entitlementManager.purchase(product)
            if ok { dismiss() }
        } else {
            entitlementManager.lastErrorMessage = "当前构建尚未上架 App Store 内购商品（StoreKit 未返回正式商品）。如果是内测版本，可在下方打开「内测体验开关：临时解锁 Pro」完整体验所有功能。"
        }
    }

    private var internalTestingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $entitlementManager.internalTestingProOverride) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("内测体验开关：临时解锁 Pro")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TSTheme.inkPrimary)
                    Text("仅在 StoreKit 未返回正式上架商品的内测包中显示，方便提前完整体验全部 Pro 功能。")
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkSecondary)
                }
            }
            .tint(TSTheme.aiIndigo)
        }
        .tsCardStyle(cornerRadius: 14, padding: 14, accentBorder: TSTheme.warmAmber.opacity(0.45))
    }

    private var privacyFooter: some View {
        Label("隐私承诺：所有语音识别与大模型推理 100% 在你的 iPhone 本地运行，绝不上传音频或文本。", systemImage: "lock.shield.fill")
            .font(.caption)
            .foregroundStyle(TSTheme.inkSecondary)
            .multilineTextAlignment(.center)
            .padding(.top, 4)
    }
}
