import Foundation

/// What the companion says when something goes wrong, in two sizes: a plain
/// line that fits the 40-character overlay label, and the full reason for the
/// answer card. Pure, so every message is testable without a window.
public struct CompanionNotice: Equatable, Sendable {
    /// The overlay label's limit, in characters.
    public static let limit = 40

    /// At most `limit` characters, plain words, never cut mid-word.
    public let short: String
    /// Everything we know, for the answer card.
    public let full: String

    public init(short: String, full: String) {
        self.short = Self.fit(short)
        self.full = full
    }

    /// `text` on one line within `limit` characters: whole words, then "…".
    public static func fit(_ text: String, limit: Int = limit) -> String {
        let one = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard one.count > limit else { return one }
        var out = ""
        for word in one.split(separator: " ") {
            let next = out.isEmpty ? String(word) : out + " " + word
            if next.count > limit - 1 { break }
            out = next
        }
        if out.isEmpty { out = String(one.prefix(limit - 1)) }  // one long word
        while let last = out.last, ",;:-".contains(last) { out.removeLast() }
        return out + "…"
    }

    // MARK: - Errors from the brain (`error` events)

    /// A plain line for an `error` event. Short messages pass as they are;
    /// long ones get a plain summary by code, and the card keeps the message.
    public static func error(code: String, message: String) -> CompanionNotice {
        let raw = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let msg = ["audio", "audio_empty", "audio_busy"].contains(code) ? speechMessage(raw) : raw
        if msg.count <= limit, !msg.isEmpty { return CompanionNotice(short: msg, full: withNextStep(msg, code: code)) }
        let lower = msg.lowercased()
        let short: String
        switch code {
        case "timeout":
            short = "耗时过长，已停止"
        case "stuck":
            short = "卡在同一步骤，已停止"
        case "max_turns":
            short = "已达最大步数，未能完成"
        case "unverified":
            short = "已执行，但无法确认结果"
        case "instant":
            short = "该快捷指令未能运行"
        case "insert":
            short = "未能插入文本"
        case "agent_acting":
            short = "另一个智能体正在操作"
        case "acting_lock":
            short = "无法创建操作锁"
        case "audio", "audio_busy", "audio_empty":
            short = "刚才没听清"
        case "capture_start":
            short = "屏幕录制已停止"
        default:
            short = modelProblem(lower)?.short ?? "操作未能完成"
        }
        return CompanionNotice(short: short, full: withNextStep(msg.isEmpty ? short : msg, code: code))
    }

    // Translate known speech notices without changing the event or a provider's own diagnostics.
    private static func speechMessage(_ message: String) -> String {
        switch message {
        case "No speech heard": return "没有听到说话声"
        case "Still transcribing, try again": return "仍在转写，请稍后重试"
        case "No audio: hold the talk keys": return "没有收到录音，请按住说话快捷键"
        case "Speech recognized. Task did not start.": return "已识别语音，但任务未启动"
        case "Heard stop. Could not stop the task.": return "听到了停止指令，但未能停止任务"
        case "Pick a speech model in Settings > Voice.", "Voice is off. See Settings.":
            return "请在「设置」>「语音」中选择语音模型"
        case "Speech model not ready. See Settings.": return "语音模型尚未就绪，请检查语音设置"
        case "No local Whisper server. See Settings.": return "未连接本机 Whisper 服务，请检查语音设置"
        case "Local Whisper answer unreadable.": return "无法读取本机 Whisper 的响应"
        case "Over 120 s. Say it in parts.": return "录音超过 120 秒，请分段说"
        default:
            if message.hasPrefix("No "), message.hasSuffix(" speech. See Settings.") || message.hasSuffix("speech key. See Settings.") {
                return "缺少语音识别密钥，请前往「设置」>「模型」"
            }
            if message.hasPrefix("Too long ("), message.hasSuffix(" s). Say it in parts.") {
                return "录音过长，请分段说"
            }
            if message.hasPrefix("Local Whisper "), let status = message.range(of: "(HTTP ") {
                let problem = message.contains("redirected") ? "返回重定向" : "出错"
                return "本机 Whisper \(problem) \(message[status.lowerBound...])"
            }
            return message
        }
    }

    static let keyStep = "请在「设置 > 模型」中重新输入 API Key。"
    static let quotaStep = "请稍等片刻或切换其他模型。"
    static let slowStep = "请重试，或换用更快的模型。"
    static let networkStep = "请检查网络连接或代理设置后重试。"

    static func modelProblem(_ lower: String) -> (short: String, step: String)? {
        if lower.contains("401") || lower.contains("403") || lower.contains("api key") || lower.contains("unauthorized") {
            return ("模型拒绝了 API Key", keyStep)
        } else if lower.contains("429") || lower.contains("quota") || lower.contains("rate limit") {
            return ("模型繁忙或额度已用尽", quotaStep)
        } else if lower.contains("timed out") || lower.contains("took longer") || lower.contains("timeout") {
            return ("模型响应超时", slowStep)
        } else if lower.contains("connect") || lower.contains("network") || lower.contains("offline") {
            return ("无法连接到模型", networkStep)
        }
        return nil
    }

    /// The card says what to do next for a model failure, unless the brain
    /// already did (it leads its message with the step).
    static func withNextStep(_ full: String, code: String) -> String {
        let named = ["timeout", "stuck", "max_turns", "unverified", "instant", "insert", "agent_acting", "acting_lock",
                     "audio", "audio_busy", "audio_empty", "capture_start"]
        guard !named.contains(code), let step = modelProblem(full.lowercased())?.step else { return full }
        let known = [keyStep, quotaStep, slowStep, networkStep, "Re-enter the key", "Wait a minute",
                     "Try again in a minute", "Check your connection"]
        if known.contains(where: { full.contains($0) }) { return full }
        return full + (full.hasSuffix(".") || full.hasSuffix("。") ? " " : "。") + step
    }

    // MARK: - The connection to the brain

    /// Lost the connection; Freefall is trying again by itself.
    public static func reconnecting(reason: String, attempt: Int, of total: Int) -> CompanionNotice {
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return CompanionNotice(
            short: "与推理服务断开，正在重连",
            full: "Freefall 与推理服务的连接已断开" + (why.isEmpty ? "" : "（\(why)）")
                + "，正在自动重连（第 \(attempt)/\(total) 次）。恢复连接前不会执行任何操作。")
    }

    /// Back after a lost connection.
    public static let reconnected = CompanionNotice(
        short: "已重新连接",
        full: "Freefall 已重新连接到推理服务。断线时正在运行的任务已停止，请重新发起请求。")

    /// Every try failed: the user decides what next.
    public static func gaveUp(reason: String, tries: Int) -> CompanionNotice {
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return CompanionNotice(
            short: "无法连接推理服务",
            full: "Freefall 尝试 \(tries) 次后仍无法连接到推理服务" + (why.isEmpty ? "" : "（\(why)）")
                + "。请检查「设置 > 模型 > 推理服务」，或再次提问以重新尝试。")
    }

    // MARK: - Live

    /// Live was refused because the voice stays on this Mac. Names what keeps
    /// Live off: the speech `model` picked, the "Voice stays on this Mac"
    /// switch (`whisperServer`), or, with neither set in the app, the
    /// connected brain's own choice. Both settings are named when both are
    /// on: changing only one would leave Live refused. What to do comes
    /// first, because the bubble cuts long text. For a setting it never says
    /// the voice stays here: a brain someone else started can ignore it.
    public static func liveRefused(model: LocalSpeechModel?, whisperServer: Bool) -> CompanionNotice {
        let why = "实时对话会将你的语音流式发送至对应模型。"
        if let model {
            return CompanionNotice(
                short: "已选 \(model.name)：实时对话已关闭",
                full: (whisperServer
                    ? "如需使用实时对话，请在「设置 > 语音」中将语音识别切换为「云端」，并关闭「语音保留在本机」。"
                    : "如需使用实时对话，请在「设置 > 语音 > 语音识别」中选择「云端」而非 \(model.name)。") + why)
        }
        if whisperServer {
            return CompanionNotice(
                short: "语音保留在本机：实时对话已关闭",
                full: "如需使用实时对话，请在「设置 > 语音」中关闭「语音保留在本机」。" + why)
        }
        return CompanionNotice(
            short: "推理服务限制语音在本地：实时对话已关闭",
            full: "如需使用实时对话，请使用云端 --stt 启动推理服务，或在 ~/.config/freefall/config.toml 中设置 stt。"
                + "如果你刚更改过「设置 > 语音」，请稍后再试。")
    }
}

/// When to try the brain again after the connection drops: a few quick tries
/// that back off, then stop and say so. Pure, so the schedule is testable.
public struct ReconnectPolicy: Equatable, Sendable {
    public let delays: [Double]

    public init(delays: [Double] = [0.5, 1, 2, 4, 8]) { self.delays = delays }

    public var tries: Int { delays.count }

    /// Seconds before try `attempt` (1-based), or nil when every try is used.
    public func delay(before attempt: Int) -> Double? {
        attempt >= 1 && attempt <= delays.count ? delays[attempt - 1] : nil
    }
}
