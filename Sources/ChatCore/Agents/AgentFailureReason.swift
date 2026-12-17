import Foundation

/// Classify provider diagnostics without exposing their original text (which may include prompts or keys).
enum AgentFailureReason: String, CaseIterable {
    case authentication, quota, rateLimit, timeout, network, unavailable, model, context, disconnected, noReply, unknown

    static func classify(_ raw: String?, status: Int? = nil) -> Self? {
        if let known = allCases.first(where: { $0.summary == raw }) { return known }
        let text = String((raw ?? "").prefix(8_192)).lowercased()
        func matches(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        func http(_ codes: String) -> Bool {
            matches("(?:\\bhttp(?:/\\d(?:\\.\\d)?)?|\\b(?:status(?:code|_code)?|code))\\s*[\\\":= ]*\\s*(?:\(codes))\\b|^\\s*(?:\(codes))\\b")
        }
        if matches("context[_ -](?:length|window|limit)|maximum context|上下文不足|超过.{0,24}上限") { return .context }
        if status == 401 || status == 403 || http("401|403") || matches("unauthoriz|forbidden|authenticat|invalid[_ -]api[_ -]key|credential|not logged in|认证|登录|凭据") { return .authentication }
        if status == 402 || http("402") || matches("insufficient[_ -]quota|insufficient balance|quota exceeded|余额|额度不足") { return .quota }
        if status == 429 || http("429") || matches("rate[_ -]limit|too many requests|限流|请求受限") { return .rateLimit }
        if status == 408 || status == 504 || http("408|504") || matches("timed out|timeout|etimedout|超时|未响应|未确认操作") { return .timeout }
        if (500...599).contains(status ?? 0) || http("5[0-9][0-9]") || matches("service unavailable|overloaded|bad gateway|服务暂不可用") { return .unavailable }
        if status == 404 || http("404") || matches("model[_ -]not[_ -]found|unknown model|unsupported model|模型不存在|模型不可用") { return .model }
        if matches("econn|enotfound|fetch failed|network|dns|网络|无法连接模型服务") { return .network }
        if matches("没有返回(?:完整的)?可显示|没有返回正文|未返回完整|未完成本轮回复|没有确认本轮结果") { return .noReply }
        if matches("已退出|未连接|已关闭|无法写入|协议读取|协议记录|连接断开") { return .disconnected }
        return nil
    }

    static func classifyCode(_ code: String?, status: Int?) -> Self? {
        switch code {
        case "AUTH", "ACCOUNT_SIGN_IN_REQUIRED", "ACCOUNT_TOKEN_INVALID", "INVALID_CREDENTIAL", "MISSING_CREDENTIAL": return .authentication
        case "QUOTA", "ACCOUNT_QUOTA": return .quota
        case "RATE_LIMIT": return .rateLimit
        case "CONTEXT_WINDOW_EXCEEDED": return .context
        case "TIMEOUT": return .timeout
        case "TRANSPORT": return .network
        case "SERVER": return .unavailable
        case "UNKNOWN_MODEL", "MODEL_UNSUPPORTED": return .model
        case "EMPTY_RESPONSE": return .noReply
        case "STREAM_CLOSED": return .disconnected
        default: return classify(nil, status: status)
        }
    }

    static func classifyRPC(_ error: Object?) -> Self? {
        let data = error?["data"] as? Object
        let nested = data?["error"] as? Object
        let objects = [nested, data, error].compactMap { $0 }
        let status = objects.lazy.flatMap { entry in
            ["status", "statusCode", "status_code", "code"].compactMap { key in
                entry[key] as? Int ?? (entry[key] as? String).flatMap { Int($0) }
            }
        }.first { (400...599).contains($0) }
        let fields = objects.flatMap { entry in
            ["message", "type", "code", "data", "error"].compactMap { key in
                (entry[key] as? String).map { String($0.prefix(1_024)) }
            }
        }
        return classify(fields.joined(separator: " "), status: status)
    }

    var summary: String {
        switch self {
        case .authentication: return "模型认证或访问权限不足，请检查登录和模型权限。"
        case .quota: return "模型额度或余额不足，请检查账号用量。"
        case .rateLimit: return "模型请求受限（限流），请稍后再试。"
        case .timeout: return "后端或模型服务响应超时，请检查连接后重试。"
        case .network: return "无法连接模型服务，请检查网络或代理。"
        case .unavailable: return "模型服务暂不可用，请稍后重试或换一个模型。"
        case .model: return "当前模型不可用，请检查模型配置或切换模型。"
        case .context: return "本轮上下文超过后端限制，请缩短输入或新建会话。"
        case .disconnected: return "后端连接已断开或无法通信，请重新连接。"
        case .noReply: return "模型没有返回完整的可显示回复。"
        case .unknown: return "后端没有提供可识别的错误原因，请检查模型配置或重连。"
        }
    }
}
