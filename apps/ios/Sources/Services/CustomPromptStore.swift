import Foundation
import Observation

public struct CustomPrompt: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var instruction: String
    public var systemImage: String
    public var isBuiltInTemplate: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        instruction: String,
        systemImage: String = "wand.and.stars",
        isBuiltInTemplate: Bool = false
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.instruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        self.systemImage = systemImage
        self.isBuiltInTemplate = isBuiltInTemplate
    }
}

public enum CorrectionSelection: Hashable, Sendable {
    case builtIn(CorrectionMode)
    case custom(UUID)
}

@MainActor
@Observable
public final class CustomPromptStore {
    public private(set) var prompts: [CustomPrompt] = []

    private let defaults: UserDefaults
    private let storageKey: String
    private let seededKey: String

    public static let defaultTemplates: [CustomPrompt] = [
        CustomPrompt(
            id: UUID(uuidString: "11111111-1111-4111-8111-111111111101")!,
            name: "会议纪要",
            instruction: "将语音转写整理为结构清晰的会议纪要，包含：核心议题、关键结论与下一步行动项；修正错别字并去除口语废话，严禁编造原文未提及的信息。",
            systemImage: "list.bullet.clipboard",
            isBuiltInTemplate: true
        ),
        CustomPrompt(
            id: UUID(uuidString: "11111111-1111-4111-8111-111111111102")!,
            name: "待办提炼",
            instruction: "从语音转写中提取所有待办事项、责任人（如有）与时间节点，按清晰的行动清单格式输出，去除无关闲聊，严禁虚构内容。",
            systemImage: "checklist",
            isBuiltInTemplate: true
        )
    ]

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "tinyscribe.customPrompts.v1",
        seededKey: String = "tinyscribe.customPrompts.seeded.v1"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.seededKey = seededKey
        load()
    }

    public func prompt(id: UUID) -> CustomPrompt? {
        prompts.first { $0.id == id }
    }

    public func add(name: String, instruction: String, systemImage: String = "wand.and.stars") {
        let item = CustomPrompt(name: name, instruction: instruction, systemImage: systemImage, isBuiltInTemplate: false)
        guard !item.name.isEmpty, !item.instruction.isEmpty else { return }
        prompts.append(item)
        persist()
    }

    public func update(_ prompt: CustomPrompt) {
        let cleaned = CustomPrompt(
            id: prompt.id,
            name: prompt.name,
            instruction: prompt.instruction,
            systemImage: prompt.systemImage,
            isBuiltInTemplate: prompt.isBuiltInTemplate
        )
        guard !cleaned.name.isEmpty,
              !cleaned.instruction.isEmpty,
              let idx = prompts.firstIndex(where: { $0.id == cleaned.id }) else { return }
        prompts[idx] = cleaned
        persist()
    }

    public func delete(id: UUID) {
        prompts.removeAll { $0.id == id }
        persist()
    }

    private func load() {
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([CustomPrompt].self, from: data) {
            prompts = decoded
            return
        }
        if !defaults.bool(forKey: seededKey) {
            prompts = Self.defaultTemplates
            defaults.set(true, forKey: seededKey)
            persist()
        } else {
            prompts = []
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(prompts) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
