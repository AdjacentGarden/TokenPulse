import CoreFoundation
import Darwin
import Foundation

public struct ParsedFileResult: Codable, Sendable {
    public var mtime: Double
    public var fileSize: UInt64
    public var events: [UsageEvent]
    public var snapshots: [LiveRateLimitSnapshot]

    public init(
        mtime: Double,
        fileSize: UInt64,
        events: [UsageEvent],
        snapshots: [LiveRateLimitSnapshot] = []
    ) {
        self.mtime = mtime
        self.fileSize = fileSize
        self.events = events
        self.snapshots = snapshots
    }
}

public enum LocalLogPaths {
    public static func defaultPath(for source: ProviderSource, homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        switch source {
        case .antigravity:
            return homeDirectory.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
        case .codex:
            return homeDirectory.appendingPathComponent(".codex/sessions", isDirectory: true)
        case .claudeCode:
            return homeDirectory.appendingPathComponent(".claude/projects", isDirectory: true)
        case .traeCLI:
            return homeDirectory.appendingPathComponent(".trae/cli", isDirectory: true)
        case .geminiCLI:
            return homeDirectory.appendingPathComponent(".gemini/tmp", isDirectory: true)
        default:
            return homeDirectory
        }
    }

    public static func resolvedPath(for source: ProviderSource, customPaths: [String: String]) -> URL {
        if let custom = customPaths[source.rawValue], !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expanded = (custom as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        return defaultPath(for: source)
    }
}

// MARK: - SIGBUS-Safe Streaming Byte-Level Line Scanner

private enum SafeLineScanner {
    private static let chunkSize = 262_144 // 256 KB chunks

    /// Streams newline-delimited lines from disk using FileHandle (NO mmap -> zero SIGBUS risk on active/truncated logs).
    /// Throws on open/read failure so callers never cache a transient failure as an empty result.
    static func forEachLine(at url: URL, _ body: (UnsafeRawPointer, Int) -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var pending = Data()
        pending.reserveCapacity(chunkSize)

        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }

            if pending.isEmpty {
                let remainderOffset = scanLinesInBuffer(chunk, body)
                if remainderOffset < chunk.count {
                    pending.append(chunk[remainderOffset...])
                }
            } else {
                pending.append(chunk)
                let remainderOffset = scanLinesInBuffer(pending, body)
                if remainderOffset == pending.count {
                    pending.removeAll(keepingCapacity: true)
                } else if remainderOffset > 0 {
                    pending.removeSubrange(0..<remainderOffset)
                }
            }
        }

        if !pending.isEmpty {
            pending.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                var len = rawBuf.count
                if len > 0 && base.load(fromByteOffset: len - 1, as: UInt8.self) == 0x0D {
                    len -= 1
                }
                if len > 0 {
                    body(base, len)
                }
            }
        }
    }

    static func forEachLine(in data: Data, _ body: (UnsafeRawPointer, Int) -> Void) {
        let remainderOffset = scanLinesInBuffer(data, body)
        if remainderOffset < data.count {
            data.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                let lineStart = base.advanced(by: remainderOffset)
                var len = rawBuf.count - remainderOffset
                if len > 0 && lineStart.load(fromByteOffset: len - 1, as: UInt8.self) == 0x0D {
                    len -= 1
                }
                if len > 0 {
                    body(lineStart, len)
                }
            }
        }
    }

    /// Scans all complete `\n`-terminated lines in `data` and returns the byte offset of the incomplete trailing fragment.
    private static func scanLinesInBuffer(_ data: Data, _ body: (UnsafeRawPointer, Int) -> Void) -> Int {
        var consumed = 0
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            let total = rawBuf.count
            var offset = 0
            while offset < total {
                let lineStart = base.advanced(by: offset)
                let remaining = total - offset
                guard let nl = memchr(lineStart, 0x0A, remaining) else {
                    break
                }
                let nlRaw = UnsafeRawPointer(nl)
                var lineLen = lineStart.distance(to: nlRaw)
                offset = base.distance(to: nlRaw) + 1
                consumed = offset
                if lineLen > 0 && lineStart.load(fromByteOffset: lineLen - 1, as: UInt8.self) == 0x0D {
                    lineLen -= 1
                }
                if lineLen > 0 {
                    body(lineStart, lineLen)
                }
            }
        }
        return consumed
    }

    @inline(__always)
    static func contains(_ haystack: UnsafeRawPointer, _ haystackLen: Int, needle: [UInt8]) -> Bool {
        guard haystackLen >= needle.count else { return false }
        return needle.withUnsafeBytes { nBuf in
            memmem(haystack, haystackLen, nBuf.baseAddress, nBuf.count) != nil
        }
    }

    /// Safely copies only the matched line bytes before passing to JSONSerialization (zero bytesNoCopy dangling-pointer hazard).
    static func decodeJSONObject(_ ptr: UnsafeRawPointer, _ len: Int) -> [String: Any]? {
        let copied = Data(bytes: ptr, count: len)
        return (try? JSONSerialization.jsonObject(with: copied)) as? [String: Any]
    }
}

// MARK: - Antigravity Parser

public enum AntigravityLogParser {
    private static let needlePlanner = Array("PLANNER_RESPONSE".utf8)
    private static let needleInputTokens = Array("input_tokens".utf8)
    private static let needleOutputTokens = Array("output_tokens".utf8)
    private static let needleCacheRead = Array("cache_read_tokens".utf8)

    public static func discoverFiles(root: URL) -> [URL] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var results: [URL] = []
        for convDir in children {
            let transcript = convDir
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
                .appendingPathComponent("transcript.jsonl")
            if fm.fileExists(atPath: transcript.path) {
                results.append(transcript)
            }
        }
        return results
    }

    public static func parseFile(at url: URL) throws -> [UsageEvent] {
        let convID = url.deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .lastPathComponent
        var acc = Acc(sessionID: convID)
        try SafeLineScanner.forEachLine(at: url) { ptr, len in
            acc.processLine(ptr, len)
        }
        return acc.finish()
    }

    public static func parseContent(_ text: String, sessionID: String) -> [UsageEvent] {
        var acc = Acc(sessionID: sessionID)
        SafeLineScanner.forEachLine(in: Data(text.utf8)) { ptr, len in
            acc.processLine(ptr, len)
        }
        return acc.finish()
    }

    private struct Acc {
        let sessionID: String
        var eventsByKey: [String: UsageEvent] = [:]
        var lineIndex = 0

        mutating func processLine(_ ptr: UnsafeRawPointer, _ len: Int) {
            lineIndex += 1
            guard SafeLineScanner.contains(ptr, len, needle: needlePlanner) else { return }
            let hasAnyTokenField = SafeLineScanner.contains(ptr, len, needle: needleInputTokens)
                || SafeLineScanner.contains(ptr, len, needle: needleOutputTokens)
                || SafeLineScanner.contains(ptr, len, needle: needleCacheRead)
            guard hasAnyTokenField else { return }

            guard let obj = SafeLineScanner.decodeJSONObject(ptr, len) else { return }
            guard (obj["type"] as? String) == "PLANNER_RESPONSE" else { return }
            guard let ts = ISO8601Parser.parse(obj["created_at"] as? String) else { return }

            let freshInput = safeIntValue(obj["input_tokens"])
            let cacheRead = safeIntValue(obj["cache_read_tokens"])
            let cacheWrite = safeIntValue(obj["cache_write_tokens"])
            let outputTotal = safeIntValue(obj["output_tokens"])
            let thinking = saturatingAdd(safeIntValue(obj["thinking_tokens"]), safeIntValue(obj["reasoning_tokens"]))
            let regularOutput = thinking > 0 && thinking <= outputTotal ? (outputTotal - thinking) : outputTotal

            let breakdown = TokenBreakdown(
                freshInput: freshInput,
                regularOutput: regularOutput,
                cacheRead: cacheRead,
                cacheWrite: cacheWrite,
                thinking: thinking
            )
            guard breakdown.totalTokens > 0 else { return }

            let model = (obj["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedModel = (model?.isEmpty == false ? model! : "antigravity-default")

            // Safely handle null/missing step_index without colliding on "Optional(<null>)"
            let stepKey: String
            if let stepInt = safeOptionalIntValue(obj["step_index"]) {
                stepKey = "step-\(stepInt)"
            } else if let stepStr = obj["step_index"] as? String, !stepStr.isEmpty {
                stepKey = "step-\(stepStr)"
            } else {
                stepKey = "line-\(lineIndex)"
            }

            let dedupKey = "ag::\(sessionID)::\(stepKey)"
            let category = PricingCatalog.classifyCategory(source: .antigravity, model: resolvedModel, tokens: breakdown)
            let candidate = UsageEvent(
                id: dedupKey,
                timestamp: ts,
                source: .antigravity,
                model: resolvedModel,
                category: category,
                tokens: breakdown,
                sessionID: sessionID
            )
            if let existing = eventsByKey[dedupKey] {
                if candidate.tokens.totalTokens >= existing.tokens.totalTokens {
                    eventsByKey[dedupKey] = candidate
                }
            } else {
                eventsByKey[dedupKey] = candidate
            }
        }

        func finish() -> [UsageEvent] {
            Array(eventsByKey.values)
        }
    }
}

// MARK: - Codex CLI & Trae CLI Parser

public enum CodexLogParser {
    private static let needleTurnContext = Array("\"turn_context\"".utf8)
    private static let needleSessionMeta = Array("\"session_meta\"".utf8)
    private static let needleTUR = Array("\"token_usage_record\"".utf8)
    private static let needleTokenCount = Array("\"token_count\"".utf8)
    private static let needleResponseItem = Array("\"response_item\"".utf8)

    public static func discoverFiles(root: URL) -> [URL] {
        var files: [URL] = []
        let fm = FileManager.default
        if fm.fileExists(atPath: root.path) {
            files.append(contentsOf: discoverFilesRecursively(root: root, pathExtension: "jsonl"))
        }
        let parent = root.deletingLastPathComponent()
        // Always check archived_sessions beside sessions/ even if primary sessions/ is missing
        let archived = parent.appendingPathComponent("archived_sessions", isDirectory: true)
        if fm.fileExists(atPath: archived.path) {
            files.append(contentsOf: discoverFilesRecursively(root: archived, pathExtension: "jsonl"))
        }
        // When using default ~/.codex/sessions, also discover sibling ~/.codex-* profiles
        if parent.lastPathComponent == ".codex" {
            let homeDir = parent.deletingLastPathComponent()
            if let entries = try? fm.contentsOfDirectory(at: homeDir, includingPropertiesForKeys: [.isDirectoryKey]) {
                for entry in entries where entry.lastPathComponent.hasPrefix(".codex-") {
                    for sub in ["sessions", "archived_sessions"] {
                        let subDir = entry.appendingPathComponent(sub, isDirectory: true)
                        if fm.fileExists(atPath: subDir.path) {
                            files.append(contentsOf: discoverFilesRecursively(root: subDir, pathExtension: "jsonl"))
                        }
                    }
                }
            }
        }
        return files
    }

    public static func discoverTraeFiles(root: URL) -> [URL] {
        var files: [URL] = []
        let fm = FileManager.default
        for sub in ["sessions", "archived_sessions"] {
            let subDir = root.appendingPathComponent(sub, isDirectory: true)
            if fm.fileExists(atPath: subDir.path) {
                files.append(contentsOf: discoverFilesRecursively(root: subDir, pathExtension: "jsonl"))
            }
        }
        return files
    }

    public static func inferProfileID(from url: URL, source: ProviderSource) -> String {
        if source == .traeCLI { return ".trae" }
        for comp in url.pathComponents where comp.hasPrefix(".codex") {
            return comp
        }
        return ".codex"
    }

    public static func parseFile(at url: URL, source: ProviderSource = .codex) throws -> (events: [UsageEvent], snapshots: [LiveRateLimitSnapshot]) {
        let profileID = inferProfileID(from: url, source: source)
        var acc = Acc(sessionID: url.deletingPathExtension().lastPathComponent, source: source, profileID: profileID)
        try SafeLineScanner.forEachLine(at: url) { ptr, len in
            acc.processLine(ptr, len)
        }
        return acc.finish()
    }

    public static func parseContent(_ text: String, sessionID: String, source: ProviderSource = .codex, profileID: String = ".codex") -> (events: [UsageEvent], snapshots: [LiveRateLimitSnapshot]) {
        var acc = Acc(sessionID: sessionID, source: source, profileID: profileID)
        SafeLineScanner.forEachLine(in: Data(text.utf8)) { ptr, len in
            acc.processLine(ptr, len)
        }
        return acc.finish()
    }

    private struct Acc {
        let sessionID: String
        let source: ProviderSource
        let profileID: String
        var currentModel = "codex-default"
        var turEvents: [String: UsageEvent] = [:]
        var fallbackEvents: [UsageEvent] = []
        var snapshotsByKey: [String: LiveRateLimitSnapshot] = [:]
        var prevCumulativeTotal = 0
        var resetEpochIndex = 0
        var lineIndex = 0

        mutating func processLine(_ ptr: UnsafeRawPointer, _ len: Int) {
            lineIndex += 1
            // Field-order-independent full-line byte pre-filter (no 220/400 byte truncation)
            let isTUR = SafeLineScanner.contains(ptr, len, needle: needleTUR)
            let isTurnCtx = !isTUR && SafeLineScanner.contains(ptr, len, needle: needleTurnContext)
            let isMeta = !isTUR && !isTurnCtx && SafeLineScanner.contains(ptr, len, needle: needleSessionMeta)
            let isTokenCount = !isTUR && !isTurnCtx && !isMeta && SafeLineScanner.contains(ptr, len, needle: needleTokenCount)

            guard isTUR || isTurnCtx || isMeta || isTokenCount else { return }
            // Fast skip huge response_item payloads that happen to mention those keywords inside user code/text
            if len > 65_536 && SafeLineScanner.contains(ptr, min(len, 512), needle: needleResponseItem) {
                return
            }

            guard let obj = SafeLineScanner.decodeJSONObject(ptr, len) else { return }
            let type = obj["type"] as? String ?? ""
            guard let payload = obj["payload"] as? [String: Any] else { return }

            if type == "turn_context" {
                if let m = payload["model"] as? String, !m.isEmpty {
                    currentModel = m
                }
                return
            }

            if type == "session_meta" {
                if let m = payload["model"] as? String, !m.isEmpty {
                    currentModel = m
                } else if currentModel == "codex-default",
                          let provider = payload["model_provider"] as? String, !provider.isEmpty {
                    currentModel = "codex-\(provider)"
                }
                return
            }

            if type == "token_usage_record" {
                guard let ts = ISO8601Parser.parse(obj["timestamp"] as? String),
                      let usage = payload["usage"] as? [String: Any] else {
                    return
                }
                let breakdown = parseCodexUsageDict(usage)
                guard breakdown.totalTokens > 0 else { return }

                let responseID = payload["response_id"] as? String
                let threadOrSession = (payload["thread_id"] as? String)
                    ?? (payload["session_id"] as? String)
                    ?? sessionID
                let prefix = source == .traeCLI ? "trae" : "codex"
                let dedupKey: String
                if let rid = responseID, !rid.isEmpty {
                    if rid.count >= 20 {
                        dedupKey = "\(prefix)::\(rid)"
                    } else {
                        dedupKey = "\(prefix)::\(threadOrSession)::\(rid)"
                    }
                } else {
                    // Include ordinal or lineIndex alongside turn_id so multiple requests in the same turn never overwrite each other
                    let turnPart = (payload["turn_id"] as? String) ?? "noturn"
                    let ordPart = safeOptionalIntValue(obj["ordinal"]).map { "ord\($0)" } ?? "line\(lineIndex)"
                    dedupKey = "\(prefix)::\(threadOrSession)::\(turnPart)::\(ordPart)"
                }

                let identityModel = (payload["model_identity"] as? [String: Any])?["model"] as? String
                let model = (payload["model"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? identityModel.flatMap { $0.isEmpty ? nil : $0 }
                    ?? currentModel
                let category = PricingCatalog.classifyCategory(source: source, model: model, tokens: breakdown)
                turEvents[dedupKey] = UsageEvent(
                    id: dedupKey,
                    timestamp: ts,
                    source: source,
                    model: model,
                    category: category,
                    tokens: breakdown,
                    sessionID: threadOrSession
                )
                return
            }

            if type == "event_msg", (payload["type"] as? String) == "token_count" {
                guard let ts = ISO8601Parser.parse(obj["timestamp"] as? String) else { return }

                if let rl = payload["rate_limits"] as? [String: Any],
                   let snap = parseCodexRateLimits(rl, capturedAt: ts, source: source, profileID: profileID) {
                    let snapKey = "\(snap.profileID ?? "")::\(snap.limitID ?? "default")"
                    if let existing = snapshotsByKey[snapKey] {
                        if snap.capturedAt >= existing.capturedAt {
                            snapshotsByKey[snapKey] = snap
                        }
                    } else {
                        snapshotsByKey[snapKey] = snap
                    }
                }

                // Always track fallback deltas cleanly (handles both monotonic progression and context-limit cumulative resets)
                if let info = payload["info"] as? [String: Any],
                   let totalUsage = info["total_token_usage"] as? [String: Any] {
                    let cumTotal = safeIntValue(totalUsage["total_tokens"])
                    let isNewStep: Bool
                    if cumTotal > prevCumulativeTotal {
                        isNewStep = true
                        prevCumulativeTotal = cumTotal
                    } else if cumTotal > 0 && cumTotal < prevCumulativeTotal {
                        // Producer reset cumulative counter downward (e.g. context-limit reset): start a new epoch
                        resetEpochIndex += 1
                        prevCumulativeTotal = cumTotal
                        isNewStep = true
                    } else {
                        isNewStep = false
                    }

                    if isNewStep, let lastUsage = info["last_token_usage"] as? [String: Any] {
                        let breakdown = parseCodexUsageDict(lastUsage)
                        if breakdown.totalTokens > 0 {
                            let prefix = source == .traeCLI ? "trae-tc" : "codex-tc"
                            let dedupKey = "\(prefix)::\(sessionID)::e\(resetEpochIndex)::\(cumTotal)"
                            let category = PricingCatalog.classifyCategory(source: source, model: currentModel, tokens: breakdown)
                            fallbackEvents.append(
                                UsageEvent(
                                    id: dedupKey,
                                    timestamp: ts,
                                    source: source,
                                    model: currentModel,
                                    category: category,
                                    tokens: breakdown,
                                    sessionID: sessionID
                                )
                            )
                        }
                    }
                }
            }
        }

        func finish() -> (events: [UsageEvent], snapshots: [LiveRateLimitSnapshot]) {
            // If file has token_usage_record events, use them; also preserve any earlier fallback events that occurred strictly before the first TUR (mixed legacy+new sessions)
            let finalEvents: [UsageEvent]
            if turEvents.isEmpty {
                finalEvents = fallbackEvents
            } else if fallbackEvents.isEmpty {
                finalEvents = Array(turEvents.values)
            } else {
                let earliestTUR = turEvents.values.map(\.timestamp).min() ?? .distantPast
                let preTURFallbacks = fallbackEvents.filter { $0.timestamp < earliestTUR.addingTimeInterval(-2.0) }
                finalEvents = Array(turEvents.values) + preTURFallbacks
            }
            return (finalEvents, Array(snapshotsByKey.values))
        }
    }

    private static func parseCodexUsageDict(_ usage: [String: Any]) -> TokenBreakdown {
        let totalIn = safeIntValue(usage["input_tokens"])
        let cacheRead = safeIntValue(usage["cached_input_tokens"])
        let cacheWrite = saturatingAdd(
            safeIntValue(usage["cache_write_input_tokens"]),
            safeIntValue(usage["cache_creation_input_tokens"])
        )
        let freshInput = max(0, totalIn - saturatingAdd(cacheRead, cacheWrite))

        let totalOut = safeIntValue(usage["output_tokens"])
        let thinking = safeIntValue(usage["reasoning_output_tokens"])
        let regularOutput = max(0, totalOut - thinking)

        return TokenBreakdown(
            freshInput: freshInput,
            regularOutput: regularOutput,
            cacheRead: cacheRead,
            cacheWrite: cacheWrite,
            thinking: thinking
        )
    }

    private static func parseCodexRateLimits(
        _ rl: [String: Any],
        capturedAt: Date,
        source: ProviderSource,
        profileID: String
    ) -> LiveRateLimitSnapshot? {
        let planRaw = (rl["plan_type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "pro"
        let limitID = (rl["limit_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let toolPrefix = source == .traeCLI ? "Trae" : "Codex"
        let planLabel = "\(toolPrefix) · \(planRaw.prefix(1).uppercased() + planRaw.dropFirst())"

        var primaryUsed: Double?
        var primaryWindow: Int?
        var primaryResets: Date?
        if let primary = rl["primary"] as? [String: Any] {
            primaryUsed = safeDoubleValue(primary["used_percent"])
            primaryWindow = safeOptionalIntValue(primary["window_minutes"])
            if let epoch = safeDoubleValue(primary["resets_at"]), epoch > 0 {
                primaryResets = Date(timeIntervalSince1970: epoch)
            }
        }

        var secondaryUsed: Double?
        var secondaryWindow: Int?
        var secondaryResets: Date?
        if let secondary = rl["secondary"] as? [String: Any] {
            secondaryUsed = safeDoubleValue(secondary["used_percent"])
            secondaryWindow = safeOptionalIntValue(secondary["window_minutes"])
            if let epoch = safeDoubleValue(secondary["resets_at"]), epoch > 0 {
                secondaryResets = Date(timeIntervalSince1970: epoch)
            }
        }

        var creditBalance: Double?
        var isUnlimited = false
        var hasOverflowCredits = false
        if let credits = rl["credits"] as? [String: Any] {
            isUnlimited = (credits["unlimited"] as? Bool) ?? false
            let hasCreds = (credits["has_credits"] as? Bool) ?? false
            if let balStr = credits["balance"] as? String {
                creditBalance = Double(balStr).flatMap { $0.isFinite ? $0 : nil }
            } else {
                creditBalance = safeDoubleValue(credits["balance"])
            }
            hasOverflowCredits = hasCreds && !isUnlimited && (creditBalance ?? 0) > 0
        }

        guard primaryUsed != nil || secondaryUsed != nil || creditBalance != nil else {
            return nil
        }

        return LiveRateLimitSnapshot(
            source: source,
            profileID: profileID,
            limitID: limitID ?? "codex",
            planLabel: planLabel,
            capturedAt: capturedAt,
            primaryUsedPercent: primaryUsed,
            primaryWindowMinutes: primaryWindow,
            primaryResetsAt: primaryResets,
            secondaryUsedPercent: secondaryUsed,
            secondaryWindowMinutes: secondaryWindow,
            secondaryResetsAt: secondaryResets,
            creditBalance: creditBalance,
            currency: "Credits",
            isUnlimited: isUnlimited,
            supportsOverflowCredits: hasOverflowCredits,
            note: "来自 \(toolPrefix) (\(profileID)) 本地会话 rate_limits"
        )
    }
}

// MARK: - Claude Code Parser

public enum ClaudeCodeLogParser {
    private static let needleUsage = Array("\"usage\"".utf8)
    private static let needleInputTokens = Array("\"input_tokens\"".utf8)
    private static let needleOutputTokens = Array("\"output_tokens\"".utf8)

    public static func discoverFiles(root: URL) -> [URL] {
        discoverFilesRecursively(root: root, pathExtension: "jsonl")
    }

    public static func parseFile(at url: URL) throws -> [UsageEvent] {
        var acc = Acc(sessionID: url.deletingPathExtension().lastPathComponent)
        try SafeLineScanner.forEachLine(at: url) { ptr, len in
            acc.processLine(ptr, len)
        }
        return acc.finish()
    }

    public static func parseContent(_ text: String, sessionID: String) -> [UsageEvent] {
        var acc = Acc(sessionID: sessionID)
        SafeLineScanner.forEachLine(in: Data(text.utf8)) { ptr, len in
            acc.processLine(ptr, len)
        }
        return acc.finish()
    }

    private struct Acc {
        let sessionID: String
        var deduped: [String: UsageEvent] = [:]
        var lineIndex = 0

        mutating func processLine(_ ptr: UnsafeRawPointer, _ len: Int) {
            lineIndex += 1
            guard SafeLineScanner.contains(ptr, len, needle: needleUsage) else { return }
            guard SafeLineScanner.contains(ptr, len, needle: needleInputTokens)
                    || SafeLineScanner.contains(ptr, len, needle: needleOutputTokens) else {
                return
            }
            guard let obj = SafeLineScanner.decodeJSONObject(ptr, len) else { return }
            guard let message = obj["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any] else {
                return
            }

            let rawModel = (message["model"] as? String) ?? (obj["requestedModel"] as? String) ?? "claude-default"
            if rawModel == "<synthetic>" || rawModel.isEmpty {
                return
            }

            guard let ts = ISO8601Parser.parse(obj["timestamp"] as? String) else { return }

            let freshInput = safeIntValue(usage["input_tokens"])
            let cacheRead = safeIntValue(usage["cache_read_input_tokens"])
            let cacheWrite = safeIntValue(usage["cache_creation_input_tokens"])
            let outputTotal = safeIntValue(usage["output_tokens"])

            var cacheWrite1h = 0
            if let cc = usage["cache_creation"] as? [String: Any] {
                cacheWrite1h = safeIntValue(cc["ephemeral_1h_input_tokens"])
            }

            var thinking = 0
            if let details = usage["output_tokens_details"] as? [String: Any] {
                thinking = saturatingAdd(safeIntValue(details["thinking_tokens"]), safeIntValue(details["reasoning_tokens"]))
            }
            // If thinking <= outputTotal, thinking is a sub-breakdown of output_tokens; otherwise keep outputTotal as regularOutput to avoid zeroing out regular output
            let regularOutput = thinking > 0 && thinking <= outputTotal ? (outputTotal - thinking) : outputTotal

            let breakdown = TokenBreakdown(
                freshInput: freshInput,
                regularOutput: regularOutput,
                cacheRead: cacheRead,
                cacheWrite: cacheWrite,
                thinking: thinking
            )
            guard breakdown.totalTokens > 0 else { return }

            let dedupKey: String
            if let msgID = message["id"] as? String, !msgID.isEmpty {
                dedupKey = "claude::\(msgID)"
            } else if let reqRef = obj["requestRef"] as? String, !reqRef.isEmpty {
                dedupKey = "claude-req::\(reqRef)"
            } else if let uuid = obj["uuid"] as? String, !uuid.isEmpty {
                dedupKey = "claude-uuid::\(sessionID)::\(uuid)"
            } else {
                dedupKey = "claude-line::\(sessionID)::\(lineIndex)"
            }

            let category = PricingCatalog.classifyCategory(source: .claudeCode, model: rawModel, tokens: breakdown)
            let cost = PricingCatalog.estimateCostUSD(model: rawModel, tokens: breakdown, cacheWrite1hTokens: cacheWrite1h)
            let candidate = UsageEvent(
                id: dedupKey,
                timestamp: ts,
                source: .claudeCode,
                model: rawModel,
                category: category,
                tokens: breakdown,
                sessionID: (obj["sessionId"] as? String) ?? sessionID,
                estimatedCostUSD: cost
            )

            if let existing = deduped[dedupKey] {
                // Strict lexicographic preference: larger totalOutput -> larger totalTokens -> newer timestamp (handles revised chunk breakdowns)
                if candidate.tokens.totalOutput > existing.tokens.totalOutput
                    || (candidate.tokens.totalOutput == existing.tokens.totalOutput && candidate.tokens.totalTokens > existing.tokens.totalTokens)
                    || (candidate.tokens.totalOutput == existing.tokens.totalOutput && candidate.tokens.totalTokens == existing.tokens.totalTokens && candidate.timestamp >= existing.timestamp) {
                    deduped[dedupKey] = candidate
                }
            } else {
                deduped[dedupKey] = candidate
            }
        }

        func finish() -> [UsageEvent] {
            Array(deduped.values)
        }
    }
}

// MARK: - Gemini CLI Parser (supports both legacy .json and newer .jsonl, plus tokens.tool)

public enum GeminiCLILogParser {
    private static let needleTokens = Array("\"tokens\"".utf8)

    public static func discoverFiles(root: URL) -> [URL] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path),
              let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsPackageDescendants]
              ) else {
            return []
        }
        var result: [URL] = []
        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            if (ext == "json" || ext == "jsonl") && fileURL.path.contains("/chats/") {
                result.append(fileURL)
            }
        }
        return result
    }

    public static func parseFile(at url: URL) throws -> [UsageEvent] {
        let sessionID = url.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == "jsonl" {
            var events: [UsageEvent] = []
            var idx = 0
            try SafeLineScanner.forEachLine(at: url) { ptr, len in
                idx += 1
                guard SafeLineScanner.contains(ptr, len, needle: needleTokens),
                      let obj = SafeLineScanner.decodeJSONObject(ptr, len) else { return }
                if let ev = parseGeminiMessage(obj, sessionID: sessionID, fallbackIdx: idx) {
                    events.append(ev)
                }
            }
            return events
        } else {
            let data = try Data(contentsOf: url)
            guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let messages = obj["messages"] as? [[String: Any]] else {
                return []
            }
            let sid = (obj["sessionId"] as? String) ?? sessionID
            var events: [UsageEvent] = []
            for (idx, msg) in messages.enumerated() {
                if let ev = parseGeminiMessage(msg, sessionID: sid, fallbackIdx: idx) {
                    events.append(ev)
                }
            }
            return events
        }
    }

    public static func parseContentJSONL(_ text: String, sessionID: String) -> [UsageEvent] {
        var events: [UsageEvent] = []
        var idx = 0
        SafeLineScanner.forEachLine(in: Data(text.utf8)) { ptr, len in
            idx += 1
            guard SafeLineScanner.contains(ptr, len, needle: needleTokens),
                  let obj = SafeLineScanner.decodeJSONObject(ptr, len) else { return }
            if let ev = parseGeminiMessage(obj, sessionID: sessionID, fallbackIdx: idx) {
                events.append(ev)
            }
        }
        return events
    }

    private static func parseGeminiMessage(_ msg: [String: Any], sessionID: String, fallbackIdx: Int) -> UsageEvent? {
        guard let tokensObj = msg["tokens"] as? [String: Any] else { return nil }
        guard let ts = ISO8601Parser.parse(msg["timestamp"] as? String) else { return nil }

        let totalIn = safeIntValue(tokensObj["input"])
        let cacheRead = safeIntValue(tokensObj["cached"])
        let toolTokens = safeIntValue(tokensObj["tool"])
        let freshInput = saturatingAdd(max(0, totalIn - cacheRead), toolTokens)
        let regularOutput = safeIntValue(tokensObj["output"])
        let thinking = safeIntValue(tokensObj["thoughts"])

        let breakdown = TokenBreakdown(
            freshInput: freshInput,
            regularOutput: regularOutput,
            cacheRead: cacheRead,
            cacheWrite: 0,
            thinking: thinking
        )
        guard breakdown.totalTokens > 0 else { return nil }

        let model = (msg["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "gemini-cli"
        let msgID = (msg["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(fallbackIdx)"
        let category = PricingCatalog.classifyCategory(source: .geminiCLI, model: model, tokens: breakdown)
        return UsageEvent(
            id: "gemini-cli::\(sessionID)::\(msgID)",
            timestamp: ts,
            source: .geminiCLI,
            model: model,
            category: category,
            tokens: breakdown,
            sessionID: sessionID
        )
    }
}

// MARK: - Safe Helpers (Boolean-Rejecting & Overflow-Proof)

private func discoverFilesRecursively(root: URL, pathExtension: String) -> [URL] {
    let fm = FileManager.default
    guard fm.fileExists(atPath: root.path),
          let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsPackageDescendants]
          ) else {
        return []
    }
    var result: [URL] = []
    for case let fileURL as URL in enumerator {
        if fileURL.pathExtension == pathExtension {
            result.append(fileURL)
        }
    }
    return result
}

internal func isNSBoolean(_ value: Any) -> Bool {
    guard let num = value as? NSNumber else { return false }
    return CFGetTypeID(num) == CFBooleanGetTypeID()
}

internal func safeIntValue(_ value: Any?) -> Int {
    guard let val = value, !isNSBoolean(val) else { return 0 }
    if let i = val as? Int { return max(0, i) }
    if let n = val as? NSNumber {
        let d = n.doubleValue
        guard d.isFinite, d >= 0 else { return 0 }
        if d >= Double(Int.max) { return Int.max }
        return Int(d)
    }
    if let s = val as? String, let i = Int(s) { return max(0, i) }
    return 0
}

internal func safeOptionalIntValue(_ value: Any?) -> Int? {
    guard let val = value, !(val is NSNull), !isNSBoolean(val) else { return nil }
    if let i = val as? Int { return i }
    if let n = val as? NSNumber {
        let d = n.doubleValue
        guard d.isFinite, d >= Double(Int.min), d <= Double(Int.max) else { return nil }
        return Int(d)
    }
    if let s = val as? String { return Int(s) }
    return nil
}

internal func safeDoubleValue(_ value: Any?) -> Double? {
    guard let val = value, !(val is NSNull), !isNSBoolean(val) else { return nil }
    if let d = val as? Double { return d.isFinite ? d : nil }
    if let n = val as? NSNumber {
        let d = n.doubleValue
        return d.isFinite ? d : nil
    }
    if let s = val as? String, let d = Double(s), d.isFinite { return d }
    return nil
}
