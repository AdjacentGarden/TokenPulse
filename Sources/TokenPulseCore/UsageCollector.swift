import Foundation

public struct CollectionOutput: Sendable {
    public var events: [UsageEvent]
    public var liveSnapshots: [LiveRateLimitSnapshot]
    public var diagnostics: [SourceDiagnostic]

    public init(
        events: [UsageEvent],
        liveSnapshots: [LiveRateLimitSnapshot],
        diagnostics: [SourceDiagnostic]
    ) {
        self.events = events
        self.liveSnapshots = liveSnapshots
        self.diagnostics = diagnostics
    }
}

public actor UsageCollector {
    private let cacheURL: URL
    private var fileCache: [String: ParsedFileResult] = [:]
    private var hasLoadedCache = false
    /// Monotonic generation incremented on clearCache() so an in-flight collectAll() cannot re-populate cleared cache entries.
    private var cacheGeneration: UInt64 = 0

    public init(cacheURL: URL) {
        self.cacheURL = cacheURL
    }

    public func collectAll(config: AppConfig, now: Date = Date()) async -> CollectionOutput {
        loadCacheIfNeeded()
        let startGeneration = cacheGeneration

        var allEvents: [UsageEvent] = []
        var snapshotsByIdentity: [String: LiveRateLimitSnapshot] = [:]
        var diagnostics: [SourceDiagnostic] = []
        var cacheDirty = false

        // 1. Local Log Sources (incremental mtime+size cached, multi-core parallel parsing)
        for source in ProviderSource.supportedLocalSources where config.enabledLocalSources.contains(source) {
            let rootURL = LocalLogPaths.resolvedPath(for: source, customPaths: config.customPaths)
            let scanResult = await scanLocalSource(source: source, rootURL: rootURL, expectedGeneration: startGeneration)
            allEvents.append(contentsOf: scanResult.events)
            for snap in scanResult.snapshots {
                mergeSnapshot(snap, into: &snapshotsByIdentity)
            }
            diagnostics.append(scanResult.diagnostic)
            if scanResult.didMutateCache {
                cacheDirty = true
            }
        }

        if cacheDirty && startGeneration == cacheGeneration {
            saveCache()
        }

        // 2. Live API Accounts (in parallel)
        let enabledAccounts = config.apiAccounts.filter { $0.enabled }
        if !enabledAccounts.isEmpty {
            await withTaskGroup(of: APIFetchResult.self) { group in
                for account in enabledAccounts {
                    group.addTask {
                        await APIUsageFetcher.fetch(account: account, now: now)
                    }
                }
                for await res in group {
                    allEvents.append(contentsOf: res.events)
                    if let snap = res.snapshot {
                        mergeSnapshot(snap, into: &snapshotsByIdentity)
                    }
                    diagnostics.append(res.diagnostic)
                }
            }
        }

        // Deduplicate globally across overlapping files
        var dedupByID: [String: UsageEvent] = [:]
        dedupByID.reserveCapacity(allEvents.count)
        for ev in allEvents {
            if let existing = dedupByID[ev.id] {
                if ev.tokens.totalOutput > existing.tokens.totalOutput
                    || (ev.tokens.totalOutput == existing.tokens.totalOutput && ev.tokens.totalTokens > existing.tokens.totalTokens) {
                    dedupByID[ev.id] = ev
                }
            } else {
                dedupByID[ev.id] = ev
            }
        }

        let sortedEvents = dedupByID.values.sorted { $0.timestamp < $1.timestamp }
        return CollectionOutput(
            events: sortedEvents,
            liveSnapshots: Array(snapshotsByIdentity.values),
            diagnostics: diagnostics
        )
    }

    public func clearCache() {
        cacheGeneration &+= 1
        fileCache.removeAll()
        try? FileManager.default.removeItem(at: cacheURL)
    }

    // MARK: - Private Local Scanning

    private struct LocalScanResult {
        var events: [UsageEvent]
        var snapshots: [LiveRateLimitSnapshot]
        var diagnostic: SourceDiagnostic
        var didMutateCache: Bool
    }

    private struct PendingFile: Sendable {
        let key: String
        let url: URL
        let mtime: Double
        let fileSize: UInt64
    }

    private func scanLocalSource(source: ProviderSource, rootURL: URL, expectedGeneration: UInt64) async -> LocalScanResult {
        let fm = FileManager.default

        // Discover files first (for Codex, discoverFiles checks archived_sessions & ~/.codex-* even if primary sessions/ is missing!)
        let files: [URL]
        switch source {
        case .antigravity:
            files = fm.fileExists(atPath: rootURL.path) ? AntigravityLogParser.discoverFiles(root: rootURL) : []
        case .codex:
            files = CodexLogParser.discoverFiles(root: rootURL)
        case .claudeCode:
            files = fm.fileExists(atPath: rootURL.path) ? ClaudeCodeLogParser.discoverFiles(root: rootURL) : []
        case .traeCLI:
            files = fm.fileExists(atPath: rootURL.path) ? CodexLogParser.discoverTraeFiles(root: rootURL) : []
        case .geminiCLI:
            files = fm.fileExists(atPath: rootURL.path) ? GeminiCLILogParser.discoverFiles(root: rootURL) : []
        default:
            files = []
        }

        let sourcePrefix = "\(source.rawValue)::"
        let activeKeys = Set(files.map { "\(sourcePrefix)\($0.path)" })

        // Prune stale cache entries belonging to deleted files for this source
        var didMutate = false
        if expectedGeneration == cacheGeneration {
            let staleKeys = fileCache.keys.filter { $0.hasPrefix(sourcePrefix) && !activeKeys.contains($0) }
            if !staleKeys.isEmpty {
                for k in staleKeys { fileCache.removeValue(forKey: k) }
                didMutate = true
            }
        }

        if files.isEmpty && !fm.fileExists(atPath: rootURL.path) {
            return LocalScanResult(
                events: [],
                snapshots: [],
                diagnostic: SourceDiagnostic(
                    id: "local-\(source.rawValue)",
                    source: source,
                    title: source.displayName,
                    pathOrEndpoint: rootURL.path,
                    statusMessage: "目录不存在（未安装或尚无日志）",
                    isError: false
                ),
                didMutateCache: didMutate
            )
        }

        var collectedEvents: [UsageEvent] = []
        var snapshotsByKey: [String: LiveRateLimitSnapshot] = [:]
        var cacheHits = 0
        var readErrors = 0
        var pending: [PendingFile] = []

        for fileURL in files {
            guard let attrs = try? fm.attributesOfItem(atPath: fileURL.path) else {
                readErrors += 1
                continue
            }
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
            let key = "\(sourcePrefix)\(fileURL.path)"

            if expectedGeneration == cacheGeneration,
               let cached = fileCache[key],
               abs(cached.mtime - mtime) < 0.001,
               cached.fileSize == fileSize {
                cacheHits += 1
                collectedEvents.append(contentsOf: cached.events)
                for snap in cached.snapshots {
                    mergeSnapshot(snap, into: &snapshotsByKey)
                }
            } else {
                pending.append(PendingFile(key: key, url: fileURL, mtime: mtime, fileSize: fileSize))
            }
        }

        if !pending.isEmpty {
            let maxConcurrency = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))
            let newlyParsed: [(String, ParsedFileResult?)] = await withTaskGroup(of: (String, ParsedFileResult?).self) { group in
                var iterator = pending.makeIterator()
                for _ in 0..<maxConcurrency {
                    if let next = iterator.next() {
                        group.addTask {
                            Self.parseSingleFile(source: source, file: next)
                        }
                    }
                }
                var results: [(String, ParsedFileResult?)] = []
                results.reserveCapacity(pending.count)
                for await pair in group {
                    results.append(pair)
                    if let next = iterator.next() {
                        group.addTask {
                            Self.parseSingleFile(source: source, file: next)
                        }
                    }
                }
                return results
            }

            for (key, parsedOpt) in newlyParsed {
                guard let parsed = parsedOpt else {
                    // NEVER cache transient read failures!
                    readErrors += 1
                    continue
                }
                if expectedGeneration == cacheGeneration {
                    fileCache[key] = parsed
                    didMutate = true
                }
                collectedEvents.append(contentsOf: parsed.events)
                for snap in parsed.snapshots {
                    mergeSnapshot(snap, into: &snapshotsByKey)
                }
            }
        }

        let errSuffix = readErrors > 0 ? "（\(readErrors) 个文件读取失败，将在下次重试）" : ""
        let statusMsg = files.isEmpty
            ? "未发现日志文件"
            : "已扫描 \(files.count) 个文件（缓存命中 \(cacheHits)），共 \(collectedEvents.count) 条调用\(errSuffix)"

        return LocalScanResult(
            events: collectedEvents,
            snapshots: Array(snapshotsByKey.values),
            diagnostic: SourceDiagnostic(
                id: "local-\(source.rawValue)",
                source: source,
                title: source.displayName,
                pathOrEndpoint: rootURL.path,
                fileCount: files.count,
                eventCount: collectedEvents.count,
                cacheHitFiles: cacheHits,
                statusMessage: statusMsg,
                isError: readErrors > 0 && collectedEvents.isEmpty
            ),
            didMutateCache: didMutate
        )
    }

    private func mergeSnapshot(_ snap: LiveRateLimitSnapshot, into map: inout [String: LiveRateLimitSnapshot]) {
        let key = "\(snap.source.rawValue)::\(snap.accountID ?? "")::\(snap.profileID ?? "")::\(snap.limitID ?? "")"
        if let existing = map[key] {
            if snap.capturedAt >= existing.capturedAt {
                map[key] = snap
            }
        } else {
            map[key] = snap
        }
    }

    private nonisolated static func parseSingleFile(source: ProviderSource, file: PendingFile) -> (String, ParsedFileResult?) {
        do {
            let events: [UsageEvent]
            var snaps: [LiveRateLimitSnapshot] = []
            switch source {
            case .antigravity:
                events = try AntigravityLogParser.parseFile(at: file.url)
            case .codex:
                let res = try CodexLogParser.parseFile(at: file.url, source: .codex)
                events = res.events
                snaps = res.snapshots
            case .claudeCode:
                events = try ClaudeCodeLogParser.parseFile(at: file.url)
            case .traeCLI:
                let res = try CodexLogParser.parseFile(at: file.url, source: .traeCLI)
                events = res.events
                snaps = res.snapshots
            case .geminiCLI:
                events = try GeminiCLILogParser.parseFile(at: file.url)
            default:
                events = []
            }
            return (file.key, ParsedFileResult(mtime: file.mtime, fileSize: file.fileSize, events: events, snapshots: snaps))
        } catch {
            // Return nil on I/O failure so it is NEVER cached as an empty file
            return (file.key, nil)
        }
    }

    private func loadCacheIfNeeded() {
        guard !hasLoadedCache else { return }
        hasLoadedCache = true
        guard let data = try? Data(contentsOf: cacheURL),
              let decoded = try? JSONDecoder().decode([String: ParsedFileResult].self, from: data) else {
            return
        }
        fileCache = decoded
    }

    private func saveCache() {
        do {
            try FileManager.default.createDirectory(
                at: cacheURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(fileCache)
            try data.write(to: cacheURL, options: .atomic)
        } catch {
            // Non-fatal
        }
    }
}
