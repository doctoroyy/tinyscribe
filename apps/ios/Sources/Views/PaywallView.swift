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
                VStack(alignment: .leading, spacing: 24) {
                    headerSection

                    if let highlightFeature {
                        highlightNotice(highlightFeature)
                    }

                    benefitsSection

                    pricingSection

                    actionSection

                    if entitlementManager.canShowInternalTestingUnlock {
                        internalTestingSection
                    }

                    privacyFooter
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(TSTheme.surface.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .fontWeight(.medium)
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
            Text("解锁声记 Pro")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(TSTheme.inkPrimary)

            Text("全部在你的 iPhone 本地运行，永不上传云端")
                .font(.system(size: 15))
                .foregroundStyle(TSTheme.inkSecondary)
                .lineSpacing(3)
        }
        .padding(.top, 4)
    }

    private func highlightNotice(_ feature: ProFeature) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.open")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(TSTheme.aiIndigo)
            Text("升级 Pro 即可使用「\(feature.titleZH)」")
                .font(.footnote.weight(.medium))
                .foregroundStyle(TSTheme.inkPrimary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TSTheme.aiIndigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Benefits

    private var benefitsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            benefitRow(
                icon: "sparkles",
                title: "无限次本地 AI 修正与摘要",
                subtitle: "免费版每日 3 次；Pro 不限次数且支持所有离线大模型"
            )
            benefitRow(
                icon: "character.book.closed",
                title: "自定义词库与专有名词替换",
                subtitle: "人名、产品名与行业术语一次录入，转写与润色自动生效"
            )
            benefitRow(
                icon: "wand.and.stars",
                title: "自定义 AI 修正提示词",
                subtitle: "按会议纪要、采访整理或周报模板一键成稿"
            )
            benefitRow(
                icon: "doc.richtext",
                title: "专业格式导出",
                subtitle: "支持 SRT 字幕、JSON 时间轴、PDF 中文排版与 Word DOCX"
            )
            benefitRow(
                icon: "square.stack.3d.up",
                title: "多文件批量导入与家人共享",
                subtitle: "一次导入多条音视频，支持 Apple 家人共享"
            )
        }
    }

    private func benefitRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TSTheme.aiIndigo)
                .frame(width: 24, height: 24)
                .padding(.top, 1)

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
                badge: "推荐",
                product: entitlementManager.lifetimeProduct
            )

            planRow(
                choice: .annual,
                title: "按年订阅",
                subtitle: "每年自动续费 · 随时在系统设置中取消",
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
                    .foregroundStyle(isSelected ? TSTheme.inkPrimary : TSTheme.inkTertiary)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(TSTheme.inkPrimary)
                        if let badge {
                            Text(badge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(TSTheme.aiIndigo)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(TSTheme.aiIndigo.opacity(0.10), in: Capsule())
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
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? TSTheme.canvas : TSTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? TSTheme.inkPrimary : TSTheme.border, lineWidth: isSelected ? 1.5 : 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private var actionSection: some View {
        VStack(spacing: 12) {
            if entitlementManager.isPro {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                    Text("你已解锁声记 Pro")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TSTheme.aiIndigo)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(TSTheme.aiIndigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Button {
                    TSHaptics.impact(.medium)
                    Task { await triggerSelectedPurchase() }
                } label: {
                    HStack(spacing: 8) {
                        if entitlementManager.isPurchasing || isLoadingStore {
                            ProgressView()
                                .tint(TSTheme.surface)
                        }
                        Text(primaryButtonTitle)
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(TSTheme.surface)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(TSTheme.inkPrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
            .padding(.vertical, 4)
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
            entitlementManager.lastErrorMessage = "当前构建尚未从 App Store 获取到正式内购商品。如果是内测版本，可在下方开启「内测体验开关：临时解锁 Pro」完整体验全部功能。"
        }
    }

    // MARK: - Internal Testing Unlock

    private var internalTestingSection: some View {
        Toggle(isOn: $entitlementManager.internalTestingProOverride) {
            VStack(alignment: .leading, spacing: 2) {
                Text("内测体验开关：临时解锁 Pro")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(TSTheme.inkPrimary)
                Text("仅在 StoreKit 未返回正式商品的内测包中显示")
                    .font(.caption)
                    .foregroundStyle(TSTheme.inkSecondary)
            }
        }
        .tint(TSTheme.aiIndigo)
        .padding(14)
        .background(TSTheme.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(TSTheme.border, lineWidth: 0.7)
        )
    }

    private var privacyFooter: some View {
        Text("基础语音识别永久免费。所有录音、转写与本地 AI 修正均在你的设备上离线完成。")
            .font(.caption)
            .foregroundStyle(TSTheme.inkTertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
    }
}
