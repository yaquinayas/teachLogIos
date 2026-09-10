import Foundation

enum CivilTimeError: Error { case invalidTime, nonexistentTime, ambiguousTime }

enum CivilTimeResolver {
    static func resolve(day: AcademicDate, time: String, timeZoneID: String, laterOccurrence: Bool? = nil) throws -> Date {
        guard let zone = TimeZone(identifier: timeZoneID) else { throw CivilTimeError.invalidTime }
        let parts = time.split(separator: ":")
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute) else {
            throw CivilTimeError.invalidTime
        }
        let dateParts = day.value.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let components = DateComponents(year: dateParts[0], month: dateParts[1], day: dateParts[2], hour: hour, minute: minute, second: 0)
        guard let approximate = calendar.date(from: components) else { throw CivilTimeError.nonexistentTime }
        let before = calendar.startOfDay(for: approximate).addingTimeInterval(-1)
        guard let first = calendar.nextDate(after: before, matching: components, matchingPolicy: .strict, repeatedTimePolicy: .first),
              let last = calendar.nextDate(after: before, matching: components, matchingPolicy: .strict, repeatedTimePolicy: .last),
              calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: first) == components else {
            throw CivilTimeError.nonexistentTime
        }
        if first != last {
            guard let laterOccurrence else { throw CivilTimeError.ambiguousTime }
            return laterOccurrence ? last : first
        }
        return first
    }
}
