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
                VStack(spacing: 20) {
                    heroHeader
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
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("升级声记 Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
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

    private var heroHeader: some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform.badge.sparkles")
                .font(.system(size: 46))
                .foregroundStyle(.indigo)
                .padding(.top, 4)

            Text("声记 TinyScribe Pro")
                .font(.title2.weight(.bold))

            Text("100% 本地离线 · 录音绝不上传云端 · 一次买断无订阅负担")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 8) {
                Label("支持家人共享", systemImage: "person.2.fill")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.indigo.opacity(0.12), in: Capsule())
                    .foregroundStyle(.indigo)

                if entitlementManager.isPro {
                    Label("Pro 已解锁", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.green.opacity(0.14), in: Capsule())
                        .foregroundStyle(.green)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private func highlightBanner(_ feature: ProFeature) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.open.fill")
                .foregroundStyle(.indigo)
            Text("升级 Pro 即可使用「\(feature.titleZH)」")
                .font(.subheadline.weight(.medium))
            Spacer()
        }
        .padding(12)
        .background(Color.indigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }

    private var comparisonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("功能权益对比")
                    .font(.headline)
                Spacer()
                Text("免费版")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .center)
                Text("Pro")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.indigo)
                    .frame(width: 58, alignment: .center)
            }

            Divider()

            comparisonRow("无限实时录音与单文件导入", free: "支持", pro: "支持")
            comparisonRow("全文搜索、回放、TXT/MD 导出", free: "支持", pro: "支持")
            comparisonRow("端侧本地大模型修正与摘要", free: "3次/天", pro: "无限次")
            comparisonRow("自定义词库与专有名词替换", free: "—", pro: "支持")
            comparisonRow("自定义 AI 修正提示词", free: "—", pro: "支持")
            comparisonRow("SRT 字幕与 JSON 导出", free: "—", pro: "支持")
            comparisonRow("多文件批量导入转录", free: "—", pro: "支持")
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func comparisonRow(_ title: String, free: String, pro: String) -> some View {
        HStack {
            Text(title)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(free)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .center)
            Text(pro)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.indigo)
                .frame(width: 58, alignment: .center)
        }
    }

    private var pricingSection: some View {
        VStack(spacing: 12) {
            planCard(
                choice: .lifetime,
                title: "永久买断版（推荐）",
                badge: "一次付费 · 永久有效",
                price: entitlementManager.lifetimeProduct?.displayPrice ?? "$29.99 / ¥68",
                subtitle: "无续费焦虑，支持 Apple 家人共享，包含全部离线 Pro 能力"
            )

            planCard(
                choice: .annual,
                title: "按年订阅（可选）",
                badge: "轻量尝鲜",
                price: entitlementManager.annualProduct.map { "\($0.displayPrice)/年" } ?? "$9.99/年 · ¥28/年",
                subtitle: "按年解锁全部 Pro 功能，可随时在 App Store 取消"
            )
        }
    }

    private func planCard(
        choice: PlanChoice,
        title: String,
        badge: String,
        price: String,
        subtitle: String
    ) -> some View {
        let isSelected = selectedPlan == choice
        return Button {
            selectedPlan = choice
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? .indigo : .secondary)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.indigo.opacity(0.14), in: Capsule())
                            .foregroundStyle(.indigo)
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 8)

                Text(price)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? Color.indigo : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            if entitlementManager.isPro {
                Button {
                    dismiss()
                } label: {
                    Text("已解锁 Pro · 立即体验")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            } else {
                Button {
                    Task { await triggerSelectedPurchase() }
                } label: {
                    HStack {
                        if entitlementManager.isPurchasing {
                            ProgressView()
                                .tint(.white)
                        }
                        Text(purchaseButtonTitle)
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .disabled(entitlementManager.isPurchasing)
            }

            Button {
                Task { await entitlementManager.restorePurchases() }
            } label: {
                Text("恢复购买")
                    .font(.subheadline)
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
            return "立即买断 Pro（$29.99 / ¥68）"
        case .annual:
            if let p = entitlementManager.annualProduct {
                return "按年解锁 Pro（\(p.displayPrice)/年）"
            }
            return "按年解锁 Pro（$9.99/年 · ¥28/年）"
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
                    Text("仅在 StoreKit 未返回正式上架商品的内测包中显示，方便提前完整体验全部 Pro 功能。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(.indigo)
        }
        .padding(14)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
    }

    private var privacyFooter: some View {
        VStack(spacing: 4) {
            Label("隐私承诺：所有语音识别与大模型推理 100% 在你的 iPhone 本地运行，绝不上传音频或文本。", systemImage: "lock.shield.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 4)
    }
}
