import Foundation
import Testing
@testable import teachLog

struct AcademicDateTests {
    @Test(arguments: ["2024-02-29", "2026-01-01", "2026-12-31"])
    func preservesCivilDateOnRoundTrip(_ raw: String) throws {
        let value = try AcademicDate(raw)
        let encoded = try JSONEncoder().encode(value)
        #expect(String(decoding: encoded, as: UTF8.self) == "\"\(raw)\"")
        #expect(try JSONDecoder().decode(AcademicDate.self, from: encoded) == value)
    }

    @Test(arguments: ["2026-02-29", "2026-04-31", "2026-13-01", "2026-00-01",
                      "2026-01-00", "2026-1-01", "0000-01-01", "2026-01-01T00:00:00Z"])
    func rejectsInvalidCivilDates(_ raw: String) {
        #expect(throws: TeachingContextsError.invalidResponse) { try AcademicDate(raw) }
    }

    @Test func orderingCrossesYearAndMonthBoundaries() throws {
        #expect(try AcademicDate("2025-12-31") < AcademicDate("2026-01-01"))
        #expect(try AcademicDate("2026-01-31") < AcademicDate("2026-02-01"))
    }
}
