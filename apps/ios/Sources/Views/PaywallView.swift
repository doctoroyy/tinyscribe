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

    private var isLoadingStore: Bool {
        entitlementManager.isLoadingProducts || !entitlementManager.hasAttemptedProductLoad
    }

    private var selectedProduct: Product? {
        selectedPlan == .lifetime ? entitlementManager.lifetimeProduct : entitlementManager.annualProduct
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    headerSection

                    if let highlightFeature {
                        highlightNotice(highlightFeature)
                    }

                    comparisonCard

                    benefitsCard

                    pricingSection

                    actionSection

                    if entitlementManager.canShowInternalTestingUnlock {
                        internalTestingSection
                    }

                    privacyFooter
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(TSTheme.canvas.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .fontWeight(.medium)
                        .foregroundStyle(TSTheme.inkPrimary)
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

    // MARK: - Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(TSTheme.record)
                    .frame(width: 8, height: 8)
                Text("声记 PRO")
                    .font(.caption.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(TSTheme.record)
            }

            Text("把每一段声音，变成可直接发出的好文字")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(TSTheme.inkPrimary)
                .lineSpacing(3)

            Text("全部在你的 iPhone 本地离线完成，录音与文字永不离开设备。")
                .font(.system(size: 14))
                .foregroundStyle(TSTheme.inkSecondary)
                .lineSpacing(3)
        }
        .padding(.top, 4)
    }

    private func highlightNotice(_ feature: ProFeature) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.open")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(TSTheme.record)
            Text("解锁 Pro 即可使用「\(feature.titleZH)」")
                .font(.footnote.weight(.medium))
                .foregroundStyle(TSTheme.inkPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TSTheme.accentSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Free vs Pro Comparison Card

    private var comparisonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("免费版与 Pro 对比")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
                Spacer()
                Text("免费")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(TSTheme.inkSecondary)
                    .frame(width: 56, alignment: .center)
                Text("Pro")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(TSTheme.record)
                    .frame(width: 56, alignment: .center)
            }

            Divider().overlay(TSTheme.separator)

            comparisonRow("离线录音与多语种转写", free: "永久无限", pro: "永久无限")
            comparisonRow("本地 AI 整理与摘要", free: "每日 3 次", pro: "无限次")
            comparisonRow("常用人名与自定义词库", free: "—", pro: "支持")
            comparisonRow("微信/纪要/待办等模板", free: "基础", pro: "自定义")
            comparisonRow("PDF / Word / 字幕导出", free: "—", pro: "全部格式")
            comparisonRow("多文件批量导入与共享", free: "—", pro: "支持")
        }
        .tsPaperCard(cornerRadius: TSTheme.radiusMedium, padding: 16)
    }

    private func comparisonRow(_ title: String, free: String, pro: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(TSTheme.inkPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(free)
                .font(.caption)
                .foregroundStyle(TSTheme.inkSecondary)
                .frame(width: 56, alignment: .center)

            Text(pro)
                .font(.caption.weight(.semibold))
                .foregroundStyle(TSTheme.record)
                .frame(width: 56, alignment: .center)
        }
        .padding(.vertical, 2)
    }

    // MARK: - Core Benefits Card

    private var benefitsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            benefitRow(
                icon: "sparkles",
                title: "无限次本地 AI 整理与摘要",
                subtitle: "自动去口癖、改错别字、提炼摘要与待办，无需联网"
            )
            benefitRow(
                icon: "character.book.closed",
                title: "自定义词库与常用人名",
                subtitle: "人名、产品名与行业术语一次录入，转写与整理自动准确"
            )
            benefitRow(
                icon: "doc.richtext",
                title: "专业多格式导出",
                subtitle: "一键导出 PDF 中文排版、Word DOCX、SRT 字幕与时间轴"
            )
            benefitRow(
                icon: "square.stack.3d.up",
                title: "批量导入与 Apple 家人共享",
                subtitle: "一次导入多条音视频文件，买断一次全家共享"
            )
        }
        .tsPaperCard(cornerRadius: TSTheme.radiusMedium, padding: 16)
    }

    private func benefitRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(TSTheme.record)
                .frame(width: 28, height: 28)
                .background(TSTheme.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(TSTheme.inkSecondary)
                    .lineSpacing(2)
            }
        }
    }

    // MARK: - Pricing Plans (No Hardcoded Fake Prices)

    private var pricingSection: some View {
        VStack(spacing: 10) {
            planRow(
                choice: .lifetime,
                title: "终身买断",
                subtitle: "一次付费 · 永久有效 · 无需订阅",
                badge: "最划算",
                product: entitlementManager.lifetimeProduct
            )

            planRow(
                choice: .annual,
                title: "按年订阅",
                subtitle: "每年自动续费 · 随时可在系统设置取消",
                badge: nil,
                product: entitlementManager.annualProduct
            )
        }
    }

    private func planRow(
        choice: PlanChoice,
        title: String,
        subtitle: String,
        badge: String?,
        product: Product?
    ) -> some View {
        let isSelected = selectedPlan == choice

        return Button {
            TSHaptics.impact(.light)
            selectedPlan = choice
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(isSelected ? TSTheme.record : TSTheme.inkTertiary)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(TSTheme.inkPrimary)
                        if let badge {
                            Text(badge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(TSTheme.record)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(TSTheme.accentSoft, in: Capsule())
                        }
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkSecondary)
                }

                Spacer()

                if isLoadingStore {
                    ProgressView()
                        .controlSize(.small)
                } else if let product {
                    Text(product.displayPrice)
                        .font(.system(size: 17, weight: .bold).monospacedDigit())
                        .foregroundStyle(TSTheme.inkPrimary)
                } else {
                    Text("暂未上架")
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkTertiary)
                }
            }
            .padding(16)
            .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous)
                    .strokeBorder(isSelected ? TSTheme.record : TSTheme.cardBorder, lineWidth: isSelected ? 1.5 : 0.7)
            )
            .shadow(color: TSTheme.paperShadowColor, radius: isSelected ? 8 : 4, x: 0, y: 2)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private var actionSection: some View {
        VStack(spacing: 10) {
            if entitlementManager.isPro {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                    Text("你已解锁声记 Pro")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TSTheme.record)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(TSTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Button {
                    TSHaptics.impact(.medium)
                    Task { await triggerSelectedPurchase() }
                } label: {
                    HStack(spacing: 8) {
                        if entitlementManager.isPurchasing || isLoadingStore {
                            ProgressView()
                                .tint(.white)
                        }
                        Text(primaryButtonTitle)
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(TSTheme.record, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(entitlementManager.isPurchasing || isLoadingStore)
            }

            Button("恢复已购项目") {
                Task {
                    await entitlementManager.restorePurchases()
                    if entitlementManager.isPro {
                        dismiss()
                    }
                }
            }
            .font(.subheadline)
            .foregroundStyle(TSTheme.inkSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }

    private var primaryButtonTitle: String {
        if isLoadingStore {
            return "正在获取价格…"
        }
        if let product = selectedProduct {
            if selectedPlan == .lifetime {
                return "立即买断 Pro · \(product.displayPrice)"
            }
            return "按年解锁 Pro · \(product.displayPrice)"
        }
        return selectedPlan == .lifetime ? "立即买断 Pro" : "按年解锁 Pro"
    }

    private func triggerSelectedPurchase() async {
        if let product = selectedProduct {
            let ok = await entitlementManager.purchase(product)
            if ok { dismiss() }
        } else {
            entitlementManager.lastErrorMessage = "当前构建尚未从 App Store 获取到正式内购商品。如果是内测版本，可在下方开启「内测体验：临时解锁 Pro」完整体验全部功能。"
        }
    }

    // MARK: - Internal Testing Unlock

    private var internalTestingSection: some View {
        Toggle(isOn: $entitlementManager.internalTestingProOverride) {
            VStack(alignment: .leading, spacing: 2) {
                Text("内测体验：临时解锁 Pro")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(TSTheme.inkPrimary)
                Text("仅在 StoreKit 未返回正式商品的内测包中显示")
                    .font(.caption)
                    .foregroundStyle(TSTheme.inkSecondary)
            }
        }
        .tint(TSTheme.record)
        .tsPaperCard(cornerRadius: TSTheme.radiusSmall, padding: 14)
    }

    private var privacyFooter: some View {
        Text("基础离线录音与语音转写永久免费。所有处理均在你的 iPhone 本地完成。")
            .font(.caption)
            .foregroundStyle(TSTheme.inkTertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
    }
}
