import Foundation

/// 后台 AI 修正完成后的写回决策。
enum TranscriptBackgroundWriteback {
    /// 返回应当保存的记录；返回 nil 表示丢弃修正结果：
    /// - 记录已被删除（`latest` 为 nil），不能让它重新出现；
    /// - 修正期间用户手动改过正文，或其他修正任务已写入结果，保留现有内容。
    static func correctedRecord(
        original: TranscriptRecord,
        latest: TranscriptRecord?,
        result: CorrectionResult
    ) -> TranscriptRecord? {
        guard var latest else { return nil }
        guard latest.fullText == original.fullText,
              latest.correctedText == original.correctedText else { return nil }
        latest.applyCorrection(result)
        return latest
    }
}
