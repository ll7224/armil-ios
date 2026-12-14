import Foundation

/// Canonical monochrome brand icon registry for Armil Core's 33+ open multi-agent catalog (`MA-04` / `IOS-MA-02`).
/// Mirrors `desktop/src/ui/brand-icons.ts` so every built-in and custom ACP / Pi-RPC engine resolves deterministically.
public enum AgentBrandIconRegistry {
    public static let knownIconKeys: Set<String> = [
        // 3 deep-native engines
        "claude", "codex", "agy",
        // 10 domestic CN CLIs
        "dsh", "codebuddy", "mcode", "zcode", "qoder", "qwen", "kimi", "mimo", "iflow", "trae",
        // 12 international commercial CLIs
        "gemini", "cursor", "copilot", "grok", "kiro", "devin", "droid", "auggie", "junie", "vibe", "muse", "amp",
        // 8 open-source / geek CLIs
        "omp", "pi", "opencode", "cline", "kilo", "goose", "hermes", "openclaw",
        // Custom ACP / Pi-RPC fallback
        "custom",
    ]

    private static let engineToIconKey: [String: String] = [
        "claude-code": "claude",
        "claude": "claude",
        "codex": "codex",
        "agy": "agy",
        "antigravity": "agy",
        "dsh": "dsh",
        "codebuddy": "codebuddy",
        "workbuddy": "codebuddy",
        "mcode": "mcode",
        "zcode": "zcode",
        "qoder": "qoder",
        "qwen-code": "qwen",
        "qwen": "qwen",
        "kimi": "kimi",
        "mimo": "mimo",
        "iflow": "iflow",
        "trae": "trae",
        "gemini-cli": "gemini",
        "gemini": "gemini",
        "cursor": "cursor",
        "copilot": "copilot",
        "grok": "grok",
        "kiro": "kiro",
        "devin": "devin",
        "droid": "droid",
        "auggie": "auggie",
        "junie": "junie",
        "vibe": "vibe",
        "muse": "muse",
        "amp": "amp",
        "omp": "omp",
        "pi": "pi",
        "opencode": "opencode",
        "cline": "cline",
        "kilo": "kilo",
        "goose": "goose",
        "hermes": "hermes",
        "openclaw": "openclaw",
    ]

    /// Resolves any `iconKey`, `engine`, or `agentId` (e.g. `"local-claude"`, `"dsh"`, `"qwen-code"`, `"custom:corp"`)
    /// into one of the canonical monochrome vector keys, falling back cleanly to `"custom"`.
    public static func resolveKey(
        iconKey: String? = nil,
        engine: String? = nil,
        agentId: String? = nil
    ) -> String {
        let candidates = [iconKey, engine, agentId]
        for raw in candidates {
            guard let candidate = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !candidate.isEmpty else {
                continue
            }
            if knownIconKeys.contains(candidate) {
                return candidate
            }
            if let mapped = engineToIconKey[candidate] {
                return mapped
            }
            if candidate.hasPrefix("local-") {
                let stripped = String(candidate.dropFirst(6))
                if knownIconKeys.contains(stripped) {
                    return stripped
                }
                if let mapped = engineToIconKey[stripped] {
                    return mapped
                }
            }
            if candidate.hasPrefix("custom:") || candidate.hasPrefix("local-custom:") {
                return "custom"
            }
        }
        return "custom"
    }

    /// Convenience resolver directly from an `AgentDescriptor` or `agentId`.
    public static func resolveKey(for agent: AgentDescriptor?, fallbackAgentId: String? = nil) -> String {
        resolveKey(
            iconKey: agent?.iconKey,
            engine: agent?.engine ?? agent?.resolvedEngine,
            agentId: agent?.id ?? fallbackAgentId
        )
    }
}
