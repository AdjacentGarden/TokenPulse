import Foundation

public struct APIFetchResult: Sendable {
    public var events: [UsageEvent]
    public var snapshot: LiveRateLimitSnapshot?
    public var diagnostic: SourceDiagnostic
}

/// Refuses cross-origin HTTP redirects so Authorization / x-api-key headers are never forwarded to untrusted hosts.
private final class SafeRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let orig = task.originalRequest?.url,
              let next = request.url,
              orig.scheme?.lowercased() == next.scheme?.lowercased(),
              orig.host?.lowercased() == next.host?.lowercased(),
              orig.port == next.port else {
            // Reject cross-origin redirect cleanly
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

public enum APIUsageFetcher {
    private static let safeDelegate = SafeRedirectDelegate()
    private static let safeSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 30
        cfg.httpCookieStorage = nil
        cfg.urlCredentialStorage = nil
        return URLSession(configuration: cfg, delegate: safeDelegate, delegateQueue: nil)
    }()

    private static let maxPages = 30

    public static func validateBaseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              let host = comps.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        let isLocalhost = (host == "localhost" || host == "127.0.0.1" || host == "::1")
        guard scheme == "https" || (scheme == "http" && isLocalhost) else {
            return nil
        }
        // Strip stray query/fragment from base URL
        comps.query = nil
        comps.fragment = nil
        return comps.url
    }

    internal static func buildEndpointURL(base: URL, path: String, queryItems: [URLQueryItem] = []) -> URL? {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        let cleanBasePath = comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path
        let cleanRel = path.hasPrefix("/") ? path : "/\(path)"
        comps.path = cleanBasePath + cleanRel
        comps.queryItems = queryItems.isEmpty ? nil : queryItems
        return comps.url
    }

    public static func fetch(account: APIAccountConfig, now: Date = Date()) async -> APIFetchResult {
        let trimmedKey = account.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            return APIFetchResult(
                events: [],
                snapshot: nil,
                diagnostic: SourceDiagnostic(
                    id: "api-\(account.id)",
                    source: account.provider.providerSource,
                    title: account.name,
                    pathOrEndpoint: account.baseURL,
                    statusMessage: "未填写 API Key",
                    isError: true
                )
            )
        }

        guard let baseURL = validateBaseURL(account.baseURL) else {
            return APIFetchResult(
                events: [],
                snapshot: nil,
                diagnostic: SourceDiagnostic(
                    id: "api-\(account.id)",
                    source: account.provider.providerSource,
                    title: account.name,
                    pathOrEndpoint: account.baseURL,
                    statusMessage: "无效的 Base URL（仅允许 HTTPS，或本机 localhost HTTP）",
                    isError: true
                )
            )
        }

        switch account.provider {
        case .openRouter:
            return await fetchOpenRouter(account: account, baseURL: baseURL, apiKey: trimmedKey, now: now)
        case .deepSeek:
            return await fetchDeepSeek(account: account, baseURL: baseURL, apiKey: trimmedKey, now: now)
        case .openAIAdmin:
            return await fetchOpenAIAdmin(account: account, baseURL: baseURL, apiKey: trimmedKey, now: now)
        case .anthropicAdmin:
            return await fetchAnthropicAdmin(account: account, baseURL: baseURL, apiKey: trimmedKey, now: now)
        }
    }

    // MARK: - OpenRouter (/api/v1/key & /api/v1/credits)

    private static func fetchOpenRouter(account: APIAccountConfig, baseURL: URL, apiKey: String, now: Date) async -> APIFetchResult {
        guard let keyURL = buildEndpointURL(base: baseURL, path: "/api/v1/key") else {
            return invalidURLResult(account)
        }

        do {
            let keyObj = try await performGETJSON(url: keyURL, headers: ["Authorization": "Bearer \(apiKey)"])
            let dataObj = (keyObj["data"] as? [String: Any]) ?? keyObj

            let keyLimit = safeDoubleValue(dataObj["limit"])
            let keyRemaining = safeDoubleValue(dataObj["limit_remaining"])
            let cumulativeUsage = safeDoubleValue(dataObj["usage"]) ?? 0
            let limitReset = (dataObj["limit_reset"] as? String)?.lowercased()
            let isFree = (dataObj["is_free_tier"] as? Bool) ?? false

            var accountCreditsRemaining: Double?
            var accountTotalCredits: Double?
            if let creditsURL = buildEndpointURL(base: baseURL, path: "/api/v1/credits"),
               let credObj = try? await performGETJSON(url: creditsURL, headers: ["Authorization": "Bearer \(apiKey)"]),
               let credData = credObj["data"] as? [String: Any],
               let total = safeDoubleValue(credData["total_credits"]),
               let totalUsage = safeDoubleValue(credData["total_usage"]) {
                accountTotalCredits = total
                accountCreditsRemaining = max(0, total - totalUsage)
            }

            // Compute key limit percentage accurately without confusing cumulative usage with periodic limit_reset!
            var usedPercent: Double? = nil
            var displayBalance: Double? = accountCreditsRemaining
            var displayLimit: Double? = keyLimit ?? accountTotalCredits
            var displayUsed: Double? = cumulativeUsage
            var noteParts: [String] = []

            if let lim = keyLimit, lim > 0 {
                if let rem = keyRemaining {
                    let usedInWindow = max(0, lim - rem)
                    usedPercent = min(100, (usedInWindow / lim) * 100.0)
                    displayUsed = usedInWindow
                    displayBalance = rem
                } else {
                    let windowUsage: Double
                    switch limitReset {
                    case "daily": windowUsage = safeDoubleValue(dataObj["usage_daily"]) ?? cumulativeUsage
                    case "weekly": windowUsage = safeDoubleValue(dataObj["usage_weekly"]) ?? cumulativeUsage
                    case "monthly": windowUsage = safeDoubleValue(dataObj["usage_monthly"]) ?? cumulativeUsage
                    default: windowUsage = cumulativeUsage
                    }
                    usedPercent = min(100, (windowUsage / lim) * 100.0)
                    displayUsed = windowUsage
                    displayBalance = max(0, lim - windowUsage)
                }
                if let reset = limitReset, !reset.isEmpty {
                    noteParts.append("Key 周期: \(reset)")
                }
                if let acctRem = accountCreditsRemaining {
                    noteParts.append(String(format: "账户总余 $%.2f", acctRem))
                }
            } else if let acctTotal = accountTotalCredits, acctTotal > 0, let acctRem = accountCreditsRemaining {
                let acctUsed = max(0, acctTotal - acctRem)
                usedPercent = min(100, (acctUsed / acctTotal) * 100.0)
                displayLimit = acctTotal
                displayUsed = acctUsed
                displayBalance = acctRem
                noteParts.append("账户总积分同步")
            }

            // IMPORTANT: supportsOverflowCredits MUST be false for OpenRouter key limits so 99.8% usage triggers red alert!
            let snap = LiveRateLimitSnapshot(
                source: .openRouter,
                accountID: account.id,
                limitID: "openrouter-\(account.id)",
                planLabel: "\(account.name) (\(isFree ? "Free" : "Paid"))",
                capturedAt: now,
                primaryUsedPercent: usedPercent,
                creditBalance: displayBalance,
                creditLimit: displayLimit,
                creditUsed: displayUsed,
                currency: "USD",
                isUnlimited: displayLimit == nil,
                supportsOverflowCredits: false,
                note: noteParts.isEmpty ? "OpenRouter 实时余额同步" : noteParts.joined(separator: " · ")
            )

            return APIFetchResult(
                events: [],
                snapshot: snap,
                diagnostic: SourceDiagnostic(
                    id: "api-\(account.id)",
                    source: .openRouter,
                    title: account.name,
                    pathOrEndpoint: keyURL.absoluteString,
                    statusMessage: displayBalance.map { String(format: "已同步 · 余额 $%.2f", $0) } ?? "已同步",
                    isError: false
                )
            )
        } catch {
            return errorResult(account, endpoint: keyURL.absoluteString, error: error)
        }
    }

    // MARK: - DeepSeek (/user/balance)

    private static func fetchDeepSeek(account: APIAccountConfig, baseURL: URL, apiKey: String, now: Date) async -> APIFetchResult {
        guard let url = buildEndpointURL(base: baseURL, path: "/user/balance") else {
            return invalidURLResult(account)
        }

        do {
            let obj = try await performGETJSON(url: url, headers: ["Authorization": "Bearer \(apiKey)"])
            let infos = (obj["balance_infos"] as? [[String: Any]]) ?? []
            guard !infos.isEmpty else {
                throw NSError(domain: "TokenPulse.API", code: -2, userInfo: [NSLocalizedDescriptionKey: "响应缺少 balance_infos"])
            }
            let isAvailable = (obj["is_available"] as? Bool) ?? true

            // Pick first non-zero balance currency, or fallback to first entry
            let chosen = infos.first { (safeDoubleValue($0["total_balance"]) ?? 0) > 0 } ?? infos[0]
            let currency = (chosen["currency"] as? String)?.uppercased() ?? "CNY"
            let totalBalance = safeDoubleValue(chosen["total_balance"]) ?? 0
            let granted = safeDoubleValue(chosen["granted_balance"]) ?? 0
            let toppedUp = safeDoubleValue(chosen["topped_up_balance"]) ?? 0

            var note = String(format: "赠送 %.2f · 充值 %.2f %@", granted, toppedUp, currency)
            if infos.count > 1 {
                let extra = infos.compactMap { info -> String? in
                    guard let cur = info["currency"] as? String, cur.uppercased() != currency,
                          let bal = safeDoubleValue(info["total_balance"]) else { return nil }
                    return TokenFormatter.currencyRaw(bal, currency: cur)
                }
                if !extra.isEmpty {
                    note += " · 其他币种: \(extra.joined(separator: ", "))"
                }
            }
            if !isAvailable {
                note = "账户余额不可用 · " + note
            }

            let snap = LiveRateLimitSnapshot(
                source: .deepSeek,
                accountID: account.id,
                limitID: "deepseek-\(account.id)",
                planLabel: "\(account.name) · DeepSeek",
                capturedAt: now,
                primaryUsedPercent: isAvailable ? nil : 100.0,
                creditBalance: totalBalance,
                currency: currency,
                supportsOverflowCredits: false,
                note: note
            )

            return APIFetchResult(
                events: [],
                snapshot: snap,
                diagnostic: SourceDiagnostic(
                    id: "api-\(account.id)",
                    source: .deepSeek,
                    title: account.name,
                    pathOrEndpoint: url.absoluteString,
                    statusMessage: "已同步 · 余额 \(TokenFormatter.currencyRaw(totalBalance, currency: currency))",
                    isError: !isAvailable
                )
            )
        } catch {
            return errorResult(account, endpoint: url.absoluteString, error: error)
        }
    }

    // MARK: - OpenAI Organization Usage (/v1/organization/usage/completions, with full pagination)

    private static func fetchOpenAIAdmin(account: APIAccountConfig, baseURL: URL, apiKey: String, now: Date) async -> APIFetchResult {
        let startTime = Int(now.addingTimeInterval(-30 * 86400).timeIntervalSince1970)
        var events: [UsageEvent] = []
        var nextPage: String? = nil
        var pagesFetched = 0
        var lastEndpoint = baseURL.absoluteString

        do {
            repeat {
                pagesFetched += 1
                var query = [
                    URLQueryItem(name: "start_time", value: "\(startTime)"),
                    URLQueryItem(name: "bucket_width", value: "1d"),
                    URLQueryItem(name: "group_by[]", value: "model")
                ]
                if let page = nextPage, !page.isEmpty {
                    query.append(URLQueryItem(name: "page", value: page))
                }
                guard let url = buildEndpointURL(base: baseURL, path: "/v1/organization/usage/completions", queryItems: query) else {
                    return invalidURLResult(account)
                }
                lastEndpoint = url.absoluteString
                let obj = try await performGETJSON(url: url, headers: ["Authorization": "Bearer \(apiKey)"])
                let buckets = (obj["data"] as? [[String: Any]]) ?? []

                for bucket in buckets {
                    guard let startSec = safeDoubleValue(bucket["start_time"]) else { continue }
                    let ts = Date(timeIntervalSince1970: startSec)
                    let results = (bucket["results"] as? [[String: Any]]) ?? []
                    for (idx, item) in results.enumerated() {
                        let model = (item["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "openai-api"
                        let totalIn = safeIntValue(item["input_tokens"])
                        let cacheRead = safeIntValue(item["input_cached_tokens"])
                        let cacheWrite = safeIntValue(item["input_cache_creation_tokens"])
                        let freshIn = max(0, totalIn - saturatingAdd(cacheRead, cacheWrite))
                        let out = safeIntValue(item["output_tokens"])
                        let reqs = safeOptionalIntValue(item["num_model_requests"])
                        let breakdown = TokenBreakdown(freshInput: freshIn, regularOutput: out, cacheRead: cacheRead, cacheWrite: cacheWrite)
                        guard breakdown.totalTokens > 0 else { continue }
                        let cat = PricingCatalog.classifyCategory(source: .openAIAPI, model: model, tokens: breakdown)
                        events.append(
                            UsageEvent(
                                id: "openai-api::\(account.id)::\(Int(startSec))::\(model)::\(pagesFetched)-\(idx)",
                                timestamp: ts,
                                source: .openAIAPI,
                                model: model,
                                category: cat,
                                tokens: breakdown,
                                requestCount: reqs,
                                isDailyAggregate: true
                            )
                        )
                    }
                }

                let hasMore = (obj["has_more"] as? Bool) ?? false
                let candidateNext = obj["next_page"] as? String
                nextPage = (hasMore && candidateNext?.isEmpty == false) ? candidateNext : nil
            } while nextPage != nil && pagesFetched < maxPages

            let truncatedNote = (nextPage != nil) ? "（达到 \(maxPages) 页上限，结果可能不完整）" : ""
            return APIFetchResult(
                events: events,
                snapshot: nil,
                diagnostic: SourceDiagnostic(
                    id: "api-\(account.id)",
                    source: .openAIAPI,
                    title: account.name,
                    pathOrEndpoint: lastEndpoint,
                    eventCount: events.count,
                    statusMessage: "已同步 30 天用量（\(pagesFetched) 页 / \(events.count) 个日桶）\(truncatedNote)",
                    isError: nextPage != nil
                )
            )
        } catch {
            // Return error diagnostic cleanly even if earlier pages succeeded, so partial sync is never reported as full success
            return APIFetchResult(
                events: events,
                snapshot: nil,
                diagnostic: SourceDiagnostic(
                    id: "api-\(account.id)",
                    source: .openAIAPI,
                    title: account.name,
                    pathOrEndpoint: lastEndpoint,
                    eventCount: events.count,
                    statusMessage: "第 \(pagesFetched) 页拉取失败: \(error.localizedDescription)",
                    isError: true
                )
            )
        }
    }

    // MARK: - Anthropic Admin Usage (/v1/organizations/usage_report/messages, with full pagination)

    private static func fetchAnthropicAdmin(account: APIAccountConfig, baseURL: URL, apiKey: String, now: Date) async -> APIFetchResult {
        let iso = ISO8601DateFormatter()
        let startingAt = iso.string(from: now.addingTimeInterval(-30 * 86400))
        var events: [UsageEvent] = []
        var nextPage: String? = nil
        var pagesFetched = 0
        var lastEndpoint = baseURL.absoluteString

        do {
            repeat {
                pagesFetched += 1
                var query = [
                    URLQueryItem(name: "starting_at", value: startingAt),
                    URLQueryItem(name: "bucket_width", value: "1d"),
                    URLQueryItem(name: "group_by[]", value: "model")
                ]
                if let page = nextPage, !page.isEmpty {
                    query.append(URLQueryItem(name: "page", value: page))
                }
                guard let url = buildEndpointURL(base: baseURL, path: "/v1/organizations/usage_report/messages", queryItems: query) else {
                    return invalidURLResult(account)
                }
                lastEndpoint = url.absoluteString
                let obj = try await performGETJSON(
                    url: url,
                    headers: [
                        "x-api-key": apiKey,
                        "anthropic-version": "2023-06-01"
                    ]
                )
                let buckets = (obj["data"] as? [[String: Any]]) ?? []

                for bucket in buckets {
                    guard let ts = ISO8601Parser.parse(bucket["starting_at"] as? String) else { continue }
                    let results = (bucket["results"] as? [[String: Any]]) ?? []
                    for (idx, item) in results.enumerated() {
                        let model = (item["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "anthropic-api"
                        let freshIn = safeIntValue(item["uncached_input_tokens"])
                        let cacheRead = safeIntValue(item["cache_read_input_tokens"])
                        var cw5m = 0
                        var cw1h = 0
                        if let cc = item["cache_creation"] as? [String: Any] {
                            cw5m = safeIntValue(cc["ephemeral_5m_input_tokens"])
                            cw1h = safeIntValue(cc["ephemeral_1h_input_tokens"])
                        }
                        let cacheWrite = saturatingAdd(cw5m, cw1h)
                        let out = safeIntValue(item["output_tokens"])
                        let breakdown = TokenBreakdown(
                            freshInput: freshIn,
                            regularOutput: out,
                            cacheRead: cacheRead,
                            cacheWrite: cacheWrite
                        )
                        guard breakdown.totalTokens > 0 else { continue }
                        let cat = PricingCatalog.classifyCategory(source: .anthropicAPI, model: model, tokens: breakdown)
                        let cost = PricingCatalog.estimateCostUSD(model: model, tokens: breakdown, cacheWrite1hTokens: cw1h)
                        events.append(
                            UsageEvent(
                                id: "anthropic-api::\(account.id)::\(Int(ts.timeIntervalSince1970))::\(model)::\(pagesFetched)-\(idx)",
                                timestamp: ts,
                                source: .anthropicAPI,
                                model: model,
                                category: cat,
                                tokens: breakdown,
                                requestCount: nil, // Anthropic usage_report omits request count — never fabricate row count
                                isDailyAggregate: true,
                                estimatedCostUSD: cost
                            )
                        )
                    }
                }

                let hasMore = (obj["has_more"] as? Bool) ?? false
                let candidateNext = obj["next_page"] as? String
                nextPage = (hasMore && candidateNext?.isEmpty == false) ? candidateNext : nil
            } while nextPage != nil && pagesFetched < maxPages

            let truncatedNote = (nextPage != nil) ? "（达到 \(maxPages) 页上限，结果可能不完整）" : ""
            return APIFetchResult(
                events: events,
                snapshot: nil,
                diagnostic: SourceDiagnostic(
                    id: "api-\(account.id)",
                    source: .anthropicAPI,
                    title: account.name,
                    pathOrEndpoint: lastEndpoint,
                    eventCount: events.count,
                    statusMessage: "已同步 30 天用量（\(pagesFetched) 页 / \(events.count) 个日桶）\(truncatedNote)",
                    isError: nextPage != nil
                )
            )
        } catch {
            return APIFetchResult(
                events: events,
                snapshot: nil,
                diagnostic: SourceDiagnostic(
                    id: "api-\(account.id)",
                    source: .anthropicAPI,
                    title: account.name,
                    pathOrEndpoint: lastEndpoint,
                    eventCount: events.count,
                    statusMessage: "第 \(pagesFetched) 页拉取失败: \(error.localizedDescription)",
                    isError: true
                )
            )
        }
    }

    // MARK: - HTTP Helpers

    private static func performGETJSON(url: URL, headers: [String: String]) async throws -> [String: Any] {
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let (data, response) = try await safeSession.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw NSError(
                domain: "TokenPulse.API",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(body)"]
            )
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(
                domain: "TokenPulse.API",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "返回数据不是有效的 JSON 对象"]
            )
        }
        // Catch HTTP 200 API-level error payloads (e.g. {"error": {"message": "..."}})
        if let errVal = obj["error"], !(errVal is NSNull) {
            let msg: String
            if let errDict = errVal as? [String: Any] {
                msg = (errDict["message"] as? String) ?? "\(errDict)"
            } else {
                msg = "\(errVal)"
            }
            if !msg.isEmpty {
                throw NSError(
                    domain: "TokenPulse.API",
                    code: -3,
                    userInfo: [NSLocalizedDescriptionKey: "API 错误: \(msg)"]
                )
            }
        }
        return obj
    }

    private static func invalidURLResult(_ account: APIAccountConfig) -> APIFetchResult {
        APIFetchResult(
            events: [],
            snapshot: nil,
            diagnostic: SourceDiagnostic(
                id: "api-\(account.id)",
                source: account.provider.providerSource,
                title: account.name,
                pathOrEndpoint: account.baseURL,
                statusMessage: "无效的 Base URL",
                isError: true
            )
        )
    }

    private static func errorResult(_ account: APIAccountConfig, endpoint: String, error: Error) -> APIFetchResult {
        APIFetchResult(
            events: [],
            snapshot: nil,
            diagnostic: SourceDiagnostic(
                id: "api-\(account.id)",
                source: account.provider.providerSource,
                title: account.name,
                pathOrEndpoint: endpoint,
                statusMessage: "拉取失败: \(error.localizedDescription)",
                isError: true
            )
        )
    }
}
