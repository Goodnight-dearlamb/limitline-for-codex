import Foundation
import XCTest
@testable import CodexMeter

final class UsageParsingTests: XCTestCase {
    func testPopoverPlacementStaysDirectlyBelowMenuBar() {
        let origin = PopoverPlacement.origin(
            popoverSize: NSSize(width: 372, height: 430),
            buttonRect: NSRect(x: 800, y: 620, width: 72, height: 24),
            screenFrame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            visibleFrame: NSRect(x: 0, y: 0, width: 1_440, height: 875),
            statusBarThickness: 25
        )

        XCTAssertEqual(origin.x, 650)
        XCTAssertEqual(origin.y, 443)
    }

    func testPopoverPlacementRespectsScreenEdgesAndAutoHiddenMenuBar() {
        let origin = PopoverPlacement.origin(
            popoverSize: NSSize(width: 372, height: 430),
            buttonRect: NSRect(x: 1_420, y: 880, width: 20, height: 20),
            screenFrame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            visibleFrame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            statusBarThickness: 25
        )

        XCTAssertEqual(origin.x, 1_060)
        XCTAssertEqual(origin.y, 443)
    }

    func testPrefersCanonicalGeneralBucketOverModelSpecificBucket() throws {
        let data = Data(sampleResponse.utf8)
        let payload = try JSONDecoder().decode(RateLimitsResultPayload.self, from: data)
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let snapshot = UsageSnapshot.normalize(payload, now: now)

        XCTAssertEqual(snapshot.bucketId, "codex")
        XCTAssertEqual(snapshot.displayName, "通用使用限额")
        XCTAssertNil(snapshot.sessionWindow)
        XCTAssertEqual(snapshot.weeklyWindow?.remainingPercent, 98)
        XCTAssertNil(snapshot.generalWindow)
        XCTAssertEqual(snapshot.resetCreditsAvailable, 2)
        XCTAssertEqual(snapshot.fetchedAt, now)
        XCTAssertEqual(snapshot.availableLimits.map(\.displayName), ["每周额度"])
        XCTAssertEqual(snapshot.bindingLimit?.displayName, "每周额度")
    }

    func testPlusKeepsFiveHourAndWeeklyWindowsWithoutInventingPlanLogic() throws {
        let payload = try JSONDecoder().decode(
            RateLimitsResultPayload.self,
            from: Data(plusMultiWindowResponse.utf8)
        )

        let snapshot = UsageSnapshot.normalize(payload)

        XCTAssertEqual(snapshot.planType, "plus")
        XCTAssertEqual(snapshot.availableLimits.map(\.displayName), ["5 小时额度", "每周额度"])
        XCTAssertEqual(snapshot.sessionWindow?.remainingPercent, 76)
        XCTAssertEqual(snapshot.weeklyWindow?.remainingPercent, 39)
        XCTAssertEqual(snapshot.bindingLimit?.displayName, "每周额度")
        XCTAssertEqual(snapshot.bindingLimit?.window.remainingPercent, 39)
    }

    func testMeterHeightExpandsOnlyForReturnedAdditionalWindows() {
        XCTAssertEqual(MeterWindowSizing.height(forLimitCount: 0), 430)
        XCTAssertEqual(MeterWindowSizing.height(forLimitCount: 1), 430)
        XCTAssertEqual(MeterWindowSizing.height(forLimitCount: 2), 479)
    }

    func testFallsBackToLegacyWeeklyWindow() throws {
        let data = Data(legacyResponse.utf8)
        let payload = try JSONDecoder().decode(RateLimitsResultPayload.self, from: data)
        let snapshot = UsageSnapshot.normalize(payload)

        XCTAssertNil(snapshot.sessionWindow)
        XCTAssertEqual(snapshot.weeklyWindow?.remainingPercent, 75)
        XCTAssertNil(snapshot.generalWindow)
        XCTAssertEqual(snapshot.creditsBalance, "12.5")
    }

    func testPreservesUnknownDurationAsGeneralWindow() throws {
        let response = #"""
        {
          "rateLimits": {
            "limitId": "codex",
            "primary": {"usedPercent": 40, "windowDurationMins": null, "resetsAt": null},
            "planType": "unknown"
          },
          "rateLimitsByLimitId": null,
          "rateLimitResetCredits": null
        }
        """#
        let payload = try JSONDecoder().decode(RateLimitsResultPayload.self, from: Data(response.utf8))
        let snapshot = UsageSnapshot.normalize(payload)

        XCTAssertEqual(snapshot.generalWindow?.remainingPercent, 60)
        XCTAssertNil(snapshot.sessionWindow)
        XCTAssertNil(snapshot.weeklyWindow)
    }

    func testAddsAccountActivityMetadata() throws {
        let payload = try JSONDecoder().decode(RateLimitsResultPayload.self, from: Data(legacyResponse.utf8))
        let accountUsage = AccountUsageResultPayload(
            summary: AccountUsageSummaryPayload(
                currentStreakDays: 9,
                lifetimeTokens: 1_288_362_978,
                longestRunningTurnSec: nil,
                longestStreakDays: 12,
                peakDailyTokens: 209_882_274
            ),
            dailyUsageBuckets: [
                AccountUsageDailyBucketPayload(startDate: "2026-08-01", tokens: 300),
                AccountUsageDailyBucketPayload(startDate: "2026-08-03", tokens: 600)
            ]
        )
        let snapshot = UsageSnapshot.normalize(payload, accountUsage: accountUsage)

        XCTAssertEqual(snapshot.lifetimeTokens, 1_288_362_978)
        XCTAssertEqual(snapshot.currentStreakDays, 9)
        XCTAssertEqual(snapshot.peakDailyTokens, 209_882_274)
        XCTAssertEqual(snapshot.averageDailyTokens, 300)
    }

    func testUsesDailyBucketsAsPeakFallback() throws {
        let payload = try JSONDecoder().decode(RateLimitsResultPayload.self, from: Data(legacyResponse.utf8))
        let accountUsage = AccountUsageResultPayload(
            summary: AccountUsageSummaryPayload(
                currentStreakDays: nil,
                lifetimeTokens: nil,
                longestRunningTurnSec: nil,
                longestStreakDays: nil,
                peakDailyTokens: nil
            ),
            dailyUsageBuckets: [
                AccountUsageDailyBucketPayload(startDate: "2026-08-01", tokens: 50),
                AccountUsageDailyBucketPayload(startDate: "2026-08-02", tokens: 125)
            ]
        )

        let snapshot = UsageSnapshot.normalize(payload, accountUsage: accountUsage)

        XCTAssertEqual(snapshot.peakDailyTokens, 125)
        XCTAssertEqual(snapshot.averageDailyTokens, 87)
    }

    func testDetectsPendingUserInputRequest() {
        let log = #"""
        {"type":"event_msg","payload":{"type":"task_started"}}
        {"type":"response_item","payload":{"type":"custom_tool_call","call_id":"input-1","name":"request_user_input","input":"{}"}}
        """#

        XCTAssertEqual(
            CodexAttentionDetector.detect(in: Data(log.utf8)),
            .waitingForUserInput
        )
    }

    func testDetectsPendingApprovalAndClearsItAfterOutput() {
        let pending = #"""
        {"type":"event_msg","payload":{"type":"task_started"}}
        {"type":"response_item","payload":{"type":"custom_tool_call","call_id":"approval-1","name":"exec","input":"sandbox_permissions: require_escalated"}}
        """#
        XCTAssertEqual(
            CodexAttentionDetector.detect(in: Data(pending.utf8)),
            .waitingForApproval
        )

        let completed = pending + #"""

        {"type":"response_item","payload":{"type":"custom_tool_call_output","call_id":"approval-1","output":"done"}}
        """#
        XCTAssertNil(CodexAttentionDetector.detect(in: Data(completed.utf8)))
    }

    func testCompletedTurnClearsUnansweredAttentionRequest() {
        let log = #"""
        {"type":"response_item","payload":{"type":"custom_tool_call","call_id":"input-1","name":"request_user_input","input":"{}"}}
        {"type":"event_msg","payload":{"type":"task_complete"}}
        """#

        XCTAssertNil(CodexAttentionDetector.detect(in: Data(log.utf8)))
    }

    private let sampleResponse = #"""
    {
      "rateLimits": {
        "limitId": "codex",
        "primary": {"usedPercent": 2, "windowDurationMins": 10080, "resetsAt": 1800000000},
        "credits": {"hasCredits": false, "unlimited": false, "balance": "0"},
        "planType": "prolite"
      },
      "rateLimitsByLimitId": {
        "codex": {
          "limitId": "codex",
          "primary": {"usedPercent": 2, "windowDurationMins": 10080, "resetsAt": 1800000000},
          "planType": "prolite"
        },
        "codex_bengalfox": {
          "limitId": "codex_bengalfox",
          "limitName": "GPT-5.3-Codex-Spark",
          "primary": {"usedPercent": 12, "windowDurationMins": 300, "resetsAt": 1800000000},
          "secondary": {"usedPercent": 34, "windowDurationMins": 10080, "resetsAt": 1800000000},
          "planType": "prolite"
        }
      },
      "rateLimitResetCredits": {"availableCount": 2}
    }
    """#

    private let legacyResponse = #"""
    {
      "rateLimits": {
        "limitId": "codex",
        "primary": {"usedPercent": 25, "windowDurationMins": 10080, "resetsAt": 1800000000},
        "credits": {"hasCredits": true, "unlimited": false, "balance": "12.5"},
        "planType": "plus"
      },
      "rateLimitsByLimitId": null,
      "rateLimitResetCredits": null
    }
    """#

    private let plusMultiWindowResponse = #"""
    {
      "rateLimits": {
        "limitId": "codex",
        "primary": {"usedPercent": 24, "windowDurationMins": 300, "resetsAt": 1800000000},
        "secondary": {"usedPercent": 61, "windowDurationMins": 10080, "resetsAt": 1800500000},
        "credits": {"hasCredits": false, "unlimited": false, "balance": "0"},
        "planType": "plus"
      },
      "rateLimitsByLimitId": null,
      "rateLimitResetCredits": null
    }
    """#
}
