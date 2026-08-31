import Foundation

struct RateLimitWindowPayload: Codable, Sendable, Equatable {
    let usedPercent: Int
    let windowDurationMins: Int?
    let resetsAt: Int64?
}

struct CreditsPayload: Codable, Sendable, Equatable {
    let hasCredits: Bool?
    let unlimited: Bool?
    let balance: String?
}

struct RateLimitPayload: Codable, Sendable, Equatable {
    let limitId: String?
    let limitName: String?
    let primary: RateLimitWindowPayload?
    let secondary: RateLimitWindowPayload?
    let credits: CreditsPayload?
    let planType: String?
}

struct ResetCreditsPayload: Codable, Sendable, Equatable {
    let availableCount: Int
}

struct RateLimitsResultPayload: Codable, Sendable, Equatable {
    let rateLimits: RateLimitPayload
    let rateLimitsByLimitId: [String: RateLimitPayload]?
    let rateLimitResetCredits: ResetCreditsPayload?
}

struct AccountUsageSummaryPayload: Codable, Sendable, Equatable {
    let currentStreakDays: Int64?
    let lifetimeTokens: Int64?
    let longestRunningTurnSec: Int64?
    let longestStreakDays: Int64?
    let peakDailyTokens: Int64?
}

struct AccountUsageDailyBucketPayload: Codable, Sendable, Equatable {
    let startDate: String
    let tokens: Int64
}

struct AccountUsageResultPayload: Codable, Sendable, Equatable {
    let summary: AccountUsageSummaryPayload
    let dailyUsageBuckets: [AccountUsageDailyBucketPayload]?
}

struct UsageWindow: Sendable, Equatable {
    let usedPercent: Int
    let durationMinutes: Int?
    let resetsAt: Date?

    var remainingPercent: Int {
        max(0, min(100, 100 - usedPercent))
    }
}

struct UsageLimit: Sendable, Equatable, Identifiable {
    enum Slot: String, Sendable {
        case session
        case weekly
        case general
    }

    let slot: Slot
    let window: UsageWindow

    var id: String { slot.rawValue }

    var displayName: String {
        switch window.durationMinutes {
        case 300: "5 小时额度"
        case 10_080: "每周额度"
        case let minutes? where minutes > 0 && minutes.isMultiple(of: 60):
            "\(minutes / 60) 小时额度"
        default: "通用使用限额"
        }
    }

    var compactName: String {
        switch window.durationMinutes {
        case 300: "5h"
        case 10_080: "周"
        case let minutes? where minutes > 0 && minutes.isMultiple(of: 60):
            "\(minutes / 60)h"
        default: "通用"
        }
    }

    var touchBarTitle: String {
        switch window.durationMinutes {
        case 300: "5h 剩余"
        case 10_080: "每周剩余"
        default: "剩余额度"
        }
    }
}

struct UsageSnapshot: Sendable, Equatable {
    let bucketId: String
    let displayName: String
    let planType: String?
    let sessionWindow: UsageWindow?
    let weeklyWindow: UsageWindow?
    let generalWindow: UsageWindow?
    let creditsBalance: String?
    let creditsUnlimited: Bool
    let resetCreditsAvailable: Int
    let lifetimeTokens: Int64?
    let currentStreakDays: Int64?
    let peakDailyTokens: Int64?
    let averageDailyTokens: Int64?
    let fetchedAt: Date

    var availableLimits: [UsageLimit] {
        [
            sessionWindow.map { UsageLimit(slot: .session, window: $0) },
            weeklyWindow.map { UsageLimit(slot: .weekly, window: $0) },
            generalWindow.map { UsageLimit(slot: .general, window: $0) }
        ].compactMap { $0 }
    }

    var bindingLimit: UsageLimit? {
        availableLimits.min { lhs, rhs in
            if lhs.window.remainingPercent != rhs.window.remainingPercent {
                return lhs.window.remainingPercent < rhs.window.remainingPercent
            }
            return (lhs.window.durationMinutes ?? .max) < (rhs.window.durationMinutes ?? .max)
        }
    }

    static func normalize(
        _ payload: RateLimitsResultPayload,
        accountUsage: AccountUsageResultPayload? = nil,
        now: Date = Date()
    ) -> UsageSnapshot {
        let canonical = payload.rateLimitsByLimitId?["codex"]
        let selectedId = canonical?.limitId ?? payload.rateLimits.limitId ?? "codex"
        let selectedPayload = canonical ?? payload.rateLimits

        let windows = [selectedPayload.primary, selectedPayload.secondary].compactMap { $0 }
        let sessionPayload = windows.first(where: { $0.windowDurationMins == 300 })
            ?? windows.filter { ($0.windowDurationMins ?? .max) < 1_440 }.min(by: durationAscending)
        let weeklyPayload = windows.first(where: { $0.windowDurationMins == 10_080 })
            ?? windows.filter { ($0.windowDurationMins ?? 0) >= 1_440 }.max(by: durationAscending)
        let classified = [sessionPayload, weeklyPayload].compactMap { $0 }
        let generalPayload = windows.first { window in
            !classified.contains(window)
        }

        let displayName: String
        if selectedId == "codex" {
            displayName = "通用使用限额"
        } else if let limitName = selectedPayload.limitName, !limitName.isEmpty {
            displayName = limitName
        } else {
            displayName = "通用使用限额"
        }

        let dailyBuckets = accountUsage?.dailyUsageBuckets ?? []

        return UsageSnapshot(
            bucketId: selectedId,
            displayName: displayName,
            planType: selectedPayload.planType,
            sessionWindow: sessionPayload.map(UsageWindow.init),
            weeklyWindow: weeklyPayload.map(UsageWindow.init),
            generalWindow: generalPayload.map(UsageWindow.init),
            creditsBalance: selectedPayload.credits?.balance ?? payload.rateLimits.credits?.balance,
            creditsUnlimited: selectedPayload.credits?.unlimited ?? payload.rateLimits.credits?.unlimited ?? false,
            resetCreditsAvailable: payload.rateLimitResetCredits?.availableCount ?? 0,
            lifetimeTokens: accountUsage?.summary.lifetimeTokens,
            currentStreakDays: accountUsage?.summary.currentStreakDays,
            peakDailyTokens: accountUsage?.summary.peakDailyTokens ?? dailyBuckets.map(\.tokens).max(),
            averageDailyTokens: averageDailyTokens(in: dailyBuckets),
            fetchedAt: now
        )
    }

    private static func durationAscending(_ lhs: RateLimitWindowPayload, _ rhs: RateLimitWindowPayload) -> Bool {
        (lhs.windowDurationMins ?? 0) < (rhs.windowDurationMins ?? 0)
    }

    private static func averageDailyTokens(in buckets: [AccountUsageDailyBucketPayload]) -> Int64? {
        guard !buckets.isEmpty else { return nil }

        let totalsByDay = Dictionary(grouping: buckets, by: \.startDate)
            .mapValues { dayBuckets in dayBuckets.reduce(Int64(0)) { $0 + $1.tokens } }
        let total = totalsByDay.values.reduce(Int64(0), +)
        let parsedDates = totalsByDay.keys.compactMap(parseUsageDate)

        guard parsedDates.count == totalsByDay.count,
              let first = parsedDates.min(),
              let last = parsedDates.max()
        else {
            return total / Int64(max(1, totalsByDay.count))
        }

        let calendar = Calendar(identifier: .gregorian)
        let calendarDays = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
        return total / Int64(max(1, calendarDays))
    }

    private static func parseUsageDate(_ value: String) -> Date? {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        return components.date
    }
}

#if DEBUG
extension UsageSnapshot {
    static var plusPreview: UsageSnapshot {
        UsageSnapshot(
            bucketId: "codex",
            displayName: "通用使用限额",
            planType: "plus",
            sessionWindow: UsageWindow(
                usedPercent: 24,
                durationMinutes: 300,
                resetsAt: Date().addingTimeInterval(2 * 60 * 60 + 18 * 60)
            ),
            weeklyWindow: UsageWindow(
                usedPercent: 61,
                durationMinutes: 10_080,
                resetsAt: Date().addingTimeInterval(4 * 24 * 60 * 60 + 9 * 60 * 60)
            ),
            generalWindow: nil,
            creditsBalance: "0",
            creditsUnlimited: false,
            resetCreditsAvailable: 0,
            lifetimeTokens: 1_288_362_978,
            currentStreakDays: 9,
            peakDailyTokens: 209_882_274,
            averageDailyTokens: 32_209_074,
            fetchedAt: Date()
        )
    }
}
#endif

private extension UsageWindow {
    init(_ payload: RateLimitWindowPayload) {
        usedPercent = payload.usedPercent
        durationMinutes = payload.windowDurationMins
        resetsAt = payload.resetsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }
}

enum TouchBarDisplayMode: Int, CaseIterable, Identifiable, Sendable {
    case whenCodexIsActive = 0
    case always = 1
    case disabled = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .whenCodexIsActive: "Codex 位于前台时"
        case .always: "始终显示"
        case .disabled: "关闭"
        }
    }
}

enum CodexAttentionState: Sendable, Equatable {
    case waitingForUserInput
    case waitingForApproval

    var touchBarMessage: String {
        switch self {
        case .waitingForUserInput:
            "Codex 正在等待你的输入"
        case .waitingForApproval:
            "Codex 正在等待你的授权"
        }
    }
}
