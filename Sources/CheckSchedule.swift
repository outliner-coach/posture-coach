import Foundation

struct CheckSchedule: Codable, Equatable {
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    var startMinute = 570
    var endMinute = 1260

    var isValid: Bool {
        !weekdays.isEmpty && weekdays.isSubset(of: 1...7)
            && startMinute >= 0 && startMinute < endMinute && endMinute <= 1440
            && startMinute.isMultiple(of: 30) && endMinute.isMultiple(of: 30)
    }

    func nextAllowed(from date: Date, calendar: Calendar = .current) -> Date? {
        guard isValid else { return nil }
        let today = calendar.startOfDay(for: date)
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  weekdays.contains(calendar.component(.weekday, from: day)) else { continue }
            let candidate = offset == 0 ? date : day
            let minute = calendar.component(.hour, from: candidate) * 60
                + calendar.component(.minute, from: candidate)
            if minute >= endMinute { continue }
            if minute >= startMinute { return candidate }
            let components = DateComponents(hour: startMinute / 60, minute: startMinute % 60, second: 0)
            // A repeated clock time may have a second occurrence later today.
            for policy in [Calendar.RepeatedTimePolicy.first, .last] {
                guard let start = calendar.nextDate(after: candidate, matching: components,
                                                     matchingPolicy: .nextTime, repeatedTimePolicy: policy),
                      start > candidate, calendar.isDate(start, inSameDayAs: day) else { continue }
                let resolved = calendar.component(.hour, from: start) * 60 + calendar.component(.minute, from: start)
                if resolved < endMinute { return start }
            }
        }
        return nil
    }
}
