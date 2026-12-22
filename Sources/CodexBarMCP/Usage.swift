import Foundation
import MCP

enum Usage {
    static let providerPattern = #"^[a-z0-9][a-z0-9_-]{0,63}\z"#
    private static let lanes = ["primary", "secondary", "tertiary"]
    private static let stages: Set<String> = [
        "onTrack", "ahead", "slightlyAhead", "farAhead", "behind", "slightlyBehind", "farBehind"
    ]
    private static let sources: Set<String> = [
        "api", "cache", "cli", "codex-cli", "oauth", "oauth-api", "openai-web", "statusline", "web", "zai-api"
    ]

    static func arguments(provider: String?) -> [String]? {
        let base = ["codexbar", "usage", "--format", "json", "--no-credits"]
        guard let provider else { return base }
        guard safeID(provider), provider != "all", provider != "both" else { return nil }
        return base + ["--provider", provider]
    }

    static func response(data: Data, exit: Int32) -> Value {
        let error = switch exit {
        case 0: nil as String?
        case 2: "provider_unavailable"
        case 3: "invalid_response"
        case 4: "timeout"
        case 127: "codexbar_not_found"
        default: "cli_error"
        }
        guard let decoded = try? JSONDecoder().decode(Value.self, from: data),
              let entries = decoded.arrayValue ?? decoded.objectValue.map({ _ in [decoded] }) else {
            return failure(error ?? "invalid_response")
        }
        let providers = entries.compactMap(sanitize)
        var result: [String: Value] = ["providers": .array(providers)]
        if let error = error ?? (!entries.isEmpty && providers.isEmpty ? "invalid_response" : nil) {
            result["error"] = .string(error)
        }
        return .object(result)
    }

    private static func safeID(_ value: String) -> Bool {
        value.range(of: providerPattern, options: .regularExpression) != nil
    }

    private static func timestamp(_ value: Value?) -> Value? {
        guard let value, let text = value.stringValue, text.range(
            of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?(?:Z|[+-]\d{2}:\d{2})\z"#,
            options: .regularExpression
        ) != nil else { return nil }
        return value
    }

    private static func numberFields(_ row: [String: Value], _ keys: [String]) -> [String: Value] {
        row.filter { key, value in
            keys.contains(key) && value.numberValue.map { $0.isFinite && abs($0) <= 1e15 } == true
        }
    }

    private static func window(_ raw: Value?, known: Bool? = nil) -> Value? {
        guard let row = raw?.objectValue else { return nil }
        var result = numberFields(row, ["usedPercent", "windowMinutes"])
        result["resetsAt"] = timestamp(row["resetsAt"])
        if let known = known ?? row["usageKnown"]?.boolValue {
            result["usageKnown"] = .bool(known)
            if !known { result.removeValue(forKey: "usedPercent") }
        }
        return result.isEmpty ? nil : .object(result)
    }

    private static func pace(_ raw: Value?) -> Value? {
        guard let row = raw?.objectValue else { return nil }
        var result = numberFields(row, [
            "deltaPercent", "expectedUsedPercent", "etaSeconds", "runOutProbability", "speedMultiplierToReset"
        ])
        if let stage = row["stage"]?.stringValue, stages.contains(stage) { result["stage"] = .string(stage) }
        if let lasts = row["willLastToReset"]?.boolValue { result["willLastToReset"] = .bool(lasts) }
        return result.isEmpty ? nil : .object(result)
    }

    private static func sanitize(_ value: Value) -> Value? {
        guard let row = value.objectValue, let provider = row["provider"]?.stringValue, safeID(provider) else {
            return nil
        }
        var result: [String: Value] = ["provider": .string(provider)]
        if let source = row["source"]?.stringValue, sources.contains(source) { result["source"] = .string(source) }
        if let usage = row["usage"]?.objectValue {
            var clean: [String: Value] = [:]
            for lane in lanes { clean[lane] = window(usage[lane]) }
            let extras: [Value] = (usage["extraRateWindows"]?.arrayValue ?? []).compactMap { item in
                guard let extra = item.objectValue, let window = window(
                    extra["window"], known: extra["usageKnown"]?.boolValue == false ? false : nil
                ) else { return nil }
                var safe: [String: Value] = ["window": window]
                if let id = extra["id"]?.stringValue, safeID(id) { safe["id"] = .string(id) }
                return .object(safe)
            }
            if !extras.isEmpty { clean["extraRateWindows"] = .array(extras) }
            if !clean.isEmpty {
                clean["updatedAt"] = timestamp(usage["updatedAt"])
                result["usage"] = .object(clean)
            }
        }
        if let rows = row["pace"]?.objectValue {
            var clean: [String: Value] = [:]
            for (lane, raw) in rows where safeID(lane) { clean[lane] = pace(raw) }
            if !clean.isEmpty { result["pace"] = .object(clean) }
        }
        if let error = row["error"], !error.isNull {
            result["error"] = "provider_error"
        } else if result["usage"] == nil && result["pace"] == nil {
            result["error"] = "usage_unavailable"
        }
        return .object(result)
    }
}

func failure(_ error: String) -> Value {
    ["providers": [], "error": .string(error)]
}
