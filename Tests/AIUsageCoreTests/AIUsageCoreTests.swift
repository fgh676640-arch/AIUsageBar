import XCTest
@testable import AIUsageCore

final class AIUsageCoreTests: XCTestCase {
    // MARK: - ChatGPT Parser

    func testChatGPTParserReadsFiveHourAndWeeklyWindows() throws {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let json = """
        {
          "email": "user@example.com",
          "plan_type": "plus",
          "rate_limit": {
            "allowed": true,
            "limit_reached": false,
            "primary_window": {
              "used_percent": 32,
              "limit_window_seconds": 18000,
              "reset_after_seconds": 7200,
              "reset_at": 1780007200
            },
            "secondary_window": {
              "used_percent": 55,
              "limit_window_seconds": 604800,
              "reset_after_seconds": 259200,
              "reset_at": 1780259200
            }
          }
        }
        """

        let snapshot = try ChatGPTUsageParser.parse(jsonData: Data(json.utf8), now: now)
        XCTAssertEqual(snapshot.provider, .chatgpt)
        XCTAssertEqual(snapshot.planName, "Plus")
        XCTAssertEqual(snapshot.accountEmail, "user@example.com")
        XCTAssertEqual(snapshot.fiveHour?.usedPercent, 32)
        XCTAssertEqual(snapshot.fiveHour?.remainingPercent, 68)
        XCTAssertEqual(snapshot.fiveHour?.resetAt, Date(timeIntervalSince1970: 1_780_007_200))
        XCTAssertEqual(snapshot.weekly?.usedPercent, 55)
        XCTAssertEqual(snapshot.weekly?.remainingPercent, 45)
        XCTAssertEqual(snapshot.weekly?.resetAt, Date(timeIntervalSince1970: 1_780_259_200))
    }

    func testChatGPTParserIdentifiesWeeklyPrimaryWindowAndClampsOverflow() throws {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let json = """
        {
          "plan_type": "team",
          "rate_limit": {
            "allowed": false,
            "limit_reached": true,
            "primary_window": {
              "used_percent": 112,
              "limit_window_seconds": 604800,
              "reset_after_seconds": 10000
            },
            "secondary_window": null
          }
        }
        """

        let snapshot = try ChatGPTUsageParser.parse(jsonData: Data(json.utf8), now: now)
        XCTAssertNil(snapshot.fiveHour)
        XCTAssertEqual(snapshot.weekly?.usedPercent, 100)
        XCTAssertEqual(snapshot.weekly?.remainingPercent, 0)
        XCTAssertEqual(snapshot.weekly?.resetAt, now.addingTimeInterval(10_000))
        XCTAssertTrue(snapshot.isLimitReached)
    }

    // MARK: - Claude Parser

    func testClaudeOrganizationSelectionAndUsageParsing() throws {
        let orgsJSON = """
        [
          {"uuid": "org-api", "name": "API Org", "capabilities": ["api"]},
          {"uuid": "org-chat", "name": "Personal", "capabilities": ["chat", "claude_max"]}
        ]
        """
        let org = try ClaudeUsageParser.selectOrganization(from: Data(orgsJSON.utf8))
        XCTAssertEqual(org.uuid, "org-chat")

        let usageJSON = """
        {
          "five_hour": {
            "utilization": 40.5,
            "resets_at": "2026-12-11T18:30:00Z"
          },
          "seven_day": {
            "utilization": 65.0,
            "resets_at": "2026-12-16T09:00:00.000Z"
          },
          "seven_day_sonnet": {
            "utilization": 20.0,
            "resets_at": "2026-12-16T09:00:00Z"
          }
        }
        """

        let snapshot = try ClaudeUsageParser.parse(
            jsonData: Data(usageJSON.utf8),
            organization: org,
            accountEmail: "dev@example.com"
        )
        XCTAssertEqual(snapshot.provider, .claude)
        XCTAssertEqual(snapshot.planName, "Max")
        XCTAssertEqual(snapshot.fiveHour?.usedPercent, 40.5)
        XCTAssertEqual(snapshot.fiveHour?.remainingPercent, 59.5)
        XCTAssertNotNil(snapshot.fiveHour?.resetAt)
        XCTAssertEqual(snapshot.weekly?.usedPercent, 65.0)
        XCTAssertEqual(snapshot.weekly?.remainingPercent, 35.0)
        XCTAssertNotNil(snapshot.weekly?.resetAt)
        XCTAssertEqual(snapshot.extraNote, "Sonnet 주간 잔여 80%")
    }

    // MARK: - Gemini Parser

    func testGeminiGraphQLParserWithXSSIPrefixAndFractions() throws {
        let payload = """
        )]}'
        {
          "data": {
            "viewer": {
              "email": "gemini.user@gmail.com",
              "subscriptionTier": "GOOGLE_AI_PRO",
              "if_extra_usage_enabled": {
                "credits": 500
              },
              "if_can_see_usage_limits": {
                "rpcs": {
                  "getUsageInfo": {
                    "pools": [
                      {
                        "poolType": "GXU_FIVE_HOURLY",
                        "percentageUsed": 0.25,
                        "gxu": {
                          "windowRefreshesAt": "2026-12-11T20:00:00Z"
                        }
                      },
                      {
                        "poolType": "GXU_WEEKLY",
                        "percentageUsed": 0.60,
                        "gxu": {
                          "windowRefreshesAt": { "seconds": 1797400000 }
                        }
                      }
                    ]
                  }
                }
              }
            }
          }
        }
        """

        let snapshot = try GeminiUsageParser.parseGraphQL(rawPayloads: [payload])
        XCTAssertEqual(snapshot.provider, .gemini)
        XCTAssertEqual(snapshot.planName, "AI Pro")
        XCTAssertEqual(snapshot.accountEmail, "gemini.user@gmail.com")
        XCTAssertEqual(snapshot.fiveHour?.usedPercent, 25)
        XCTAssertEqual(snapshot.fiveHour?.remainingPercent, 75)
        XCTAssertNotNil(snapshot.fiveHour?.resetAt)
        XCTAssertEqual(snapshot.weekly?.usedPercent, 60)
        XCTAssertEqual(snapshot.weekly?.remainingPercent, 40)
        XCTAssertEqual(snapshot.weekly?.resetAt, Date(timeIntervalSince1970: 1_797_400_000))
    }

    func testGeminiGraphQLUnauthorizedError() {
        let denied = """
        {
          "data": { "viewer": { "if_can_see_usage_limits": null } },
          "errors": [
            { "message": "UNAUTHENTICATED", "extensions": { "grpcStatus": 16 } }
          ]
        }
        """
        XCTAssertThrowsError(try GeminiUsageParser.parseGraphQL(rawPayloads: [denied])) { error in
            XCTAssertEqual(error as? UsageParseError, .unauthorized)
        }
    }

    func testGeminiDOMFallbackKoreanUIAndResetTimes() throws {
        var cal = Calendar(identifier: .gregorian)
        let kst = TimeZone(identifier: "Asia/Seoul")!
        cal.timeZone = kst
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 1, minute: 17))!

        let fiveReset = GeminiUsageParser.parseNaturalResetDate("오전 4:49에 초기화", now: now, calendar: cal, timeZone: kst)
        XCTAssertEqual(
            fiveReset,
            cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 4, minute: 49))
        )

        let weekReset = GeminiUsageParser.parseNaturalResetDate("12월 15일 오후 5:49에 초기화", now: now, calendar: cal, timeZone: kst)
        XCTAssertEqual(
            weekReset,
            cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 17, minute: 49))
        )

        let domJSON = """
        {
          "fiveHourUsedPercent": 0,
          "fiveHourRemainingPercent": null,
          "fiveHourResetText": "오전 4:49에 초기화",
          "fiveHourResetISO": null,
          "weeklyUsedPercent": 0,
          "weeklyRemainingPercent": null,
          "weeklyResetText": "12월 15일 오후 5:49에 초기화",
          "weeklyResetISO": null,
          "planName": "AI Pro",
          "accountEmail": null
        }
        """

        let snapshot = try GeminiUsageParser.parseDOMFallback(jsonData: Data(domJSON.utf8), now: now)
        XCTAssertEqual(snapshot.planName, "AI Pro")
        XCTAssertEqual(snapshot.fiveHour?.usedPercent, 0)
        XCTAssertEqual(snapshot.fiveHour?.remainingPercent, 100)
        XCTAssertNotNil(snapshot.fiveHour?.resetAt)
        XCTAssertEqual(snapshot.weekly?.usedPercent, 0)
        XCTAssertEqual(snapshot.weekly?.remainingPercent, 100)
        XCTAssertNotNil(snapshot.weekly?.resetAt)
        XCTAssertNil(snapshot.extraNote)
    }

    // MARK: - Reset Time Formatter

    func testKoreanCountdownFormatting() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        XCTAssertEqual(
            ResetTimeFormatter.relativeCountdown(to: now.addingTimeInterval(30), now: now),
            "곧 초기화"
        )
        XCTAssertEqual(
            ResetTimeFormatter.relativeCountdown(to: now.addingTimeInterval(45 * 60), now: now),
            "45분 후"
        )
        XCTAssertEqual(
            ResetTimeFormatter.relativeCountdown(to: now.addingTimeInterval(2 * 3600 + 15 * 60), now: now),
            "2시간 15분 후"
        )
        XCTAssertEqual(
            ResetTimeFormatter.relativeCountdown(to: now.addingTimeInterval(3 * 86400 + 4 * 3600), now: now),
            "3일 4시간 후"
        )
    }
}
