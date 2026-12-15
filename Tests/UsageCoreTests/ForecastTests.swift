import XCTest
@testable import UsageCore

final class ForecastTests: XCTestCase {
    let min = 60e3
    let hour = 3600e3
    let now = 1_793_966_400_000.0

    func testRecentSamplesProjectHit() {
        let samples = [Sample(t: now - 40 * min, percent: 40), Sample(t: now - 20 * min, percent: 50), Sample(t: now, percent: 60)]
        let f = Forecaster.forecast(percent: 60, resetsAt: now + 3 * hour, durationMs: Forecaster.sessionMs, now: now, samples: samples)
        XCTAssertEqual(f.method, "recent")
        XCTAssertEqual(f.ratePerHour!, 30, accuracy: 0.001)
        XCTAssertEqual(f.hitAt, now + 80 * min)
        XCTAssertEqual(f.projectedAtReset, 100)
        XCTAssertEqual(f.pacePercent, 40, accuracy: 0.001)
    }

    func testWindowAverageFallback() {
        let f = Forecaster.forecast(percent: 10, resetsAt: now + 4 * hour, durationMs: Forecaster.sessionMs, now: now)
        XCTAssertEqual(f.method, "window-average")
        XCTAssertNil(f.hitAt)
        XCTAssertEqual(f.projectedAtReset, 50, accuracy: 0.001)
    }

    func testIdleRecentWindow() {
        let samples = [Sample(t: now - 50 * min, percent: 30), Sample(t: now - 5 * min, percent: 30)]
        let f = Forecaster.forecast(percent: 30, resetsAt: now + hour, durationMs: Forecaster.sessionMs, now: now, samples: samples)
        XCTAssertEqual(f.method, "recent")
        XCTAssertEqual(f.ratePerHour, 0)
        XCTAssertEqual(f.projectedAtReset, 30)
        XCTAssertNil(f.hitAt)
    }

    func testIgnoresSamplesBeforeWindow() {
        let samples = [Sample(t: now - 40 * min, percent: 90), Sample(t: now, percent: 5)]
        let f = Forecaster.forecast(percent: 5, resetsAt: now + 4.5 * hour, durationMs: Forecaster.sessionMs, now: now, samples: samples)
        XCTAssertEqual(f.method, "window-average")
    }

    func testLimited() {
        let f = Forecaster.forecast(percent: 100, resetsAt: now + hour, durationMs: Forecaster.sessionMs, now: now)
        XCTAssertEqual(f.method, "limited")
        XCTAssertEqual(f.hitAt, now)
    }

    func testNoUsage() {
        let f = Forecaster.forecast(percent: 0, resetsAt: now + 4 * hour, durationMs: Forecaster.sessionMs, now: now)
        XCTAssertEqual(f.method, "none")
        XCTAssertNil(f.ratePerHour)
    }

    func testTooEarlyToExtrapolate() {
        let f = Forecaster.forecast(percent: 3, resetsAt: now + Forecaster.sessionMs - 6 * min, durationMs: Forecaster.sessionMs, now: now)
        XCTAssertEqual(f.method, "none")
        XCTAssertNil(f.hitAt)
    }

    func testWindowDuration() {
        XCTAssertEqual(Forecaster.windowDuration(kind: "session", resetsAt: now + hour, now: now), Forecaster.sessionMs)
        XCTAssertEqual(Forecaster.windowDuration(kind: "weekly_scoped", resetsAt: now + hour, now: now), Forecaster.weekMs)
        XCTAssertEqual(Forecaster.windowDuration(kind: "mystery", resetsAt: now + 2 * hour, now: now), Forecaster.sessionMs)
        XCTAssertEqual(Forecaster.windowDuration(kind: "mystery", resetsAt: now + 30 * hour, now: now), Forecaster.weekMs)
    }
}
