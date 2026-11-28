import Darwin
import Foundation

public enum ISO8601Parser {
    /// Strict, fast zero-allocation parser for ISO-8601 UTC / offset timestamps.
    /// Rejects invalid calendar dates (e.g. 2026-02-30, month 13, hour 25) and trailing garbage.
    public static func parse(_ string: String?) -> Date? {
        guard let raw = string, raw.utf8.count >= 19 else { return nil }
        return raw.withCString { cstr -> Date? in
            let len = strlen(cstr)
            guard len >= 19 else { return nil }
            guard cstr[4] == 45, cstr[7] == 45, (cstr[10] == 84 || cstr[10] == 32), cstr[13] == 58, cstr[16] == 58 else {
                return nil
            }

            guard let year = parseDigits(cstr, offset: 0, count: 4),
                  let month = parseDigits(cstr, offset: 5, count: 2),
                  let day = parseDigits(cstr, offset: 8, count: 2),
                  let hour = parseDigits(cstr, offset: 11, count: 2),
                  let minute = parseDigits(cstr, offset: 14, count: 2),
                  let second = parseDigits(cstr, offset: 17, count: 2) else {
                return nil
            }

            // Strict calendar validation (prevents timegm normalization of Feb 30 / month 13)
            guard (1970...9999).contains(year),
                  (1...12).contains(month),
                  (1...daysInMonth(year: year, month: month)).contains(day),
                  (0...23).contains(hour),
                  (0...59).contains(minute),
                  (0...60).contains(second) else {
                return nil
            }

            var idx = 19
            var fracSeconds = 0.0
            if idx < len && cstr[idx] == 46 { // '.'
                idx += 1
                var digitsRead = 0
                var scale = 0.1
                while idx < len {
                    let ch = cstr[idx]
                    if ch >= 48 && ch <= 57 {
                        fracSeconds += Double(ch - 48) * scale
                        scale *= 0.1
                        digitsRead += 1
                        idx += 1
                    } else {
                        break
                    }
                }
                guard digitsRead > 0 else { return nil }
            }

            var tzOffsetSeconds = 0
            if idx < len {
                let tzChar = cstr[idx]
                if tzChar == 90 || tzChar == 122 { // 'Z' or 'z'
                    idx += 1
                    tzOffsetSeconds = 0
                } else if tzChar == 43 || tzChar == 45 { // '+' or '-'
                    let sign = tzChar == 43 ? 1 : -1
                    idx += 1
                    guard idx + 1 < len, let tzH = parseDigits(cstr, offset: idx, count: 2) else { return nil }
                    idx += 2
                    if idx < len && cstr[idx] == 58 { // optional ':'
                        idx += 1
                    }
                    guard idx + 1 < len, let tzM = parseDigits(cstr, offset: idx, count: 2) else { return nil }
                    idx += 2
                    guard (0...23).contains(tzH), (0...59).contains(tzM) else { return nil }
                    tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
                } else {
                    return nil
                }
            }

            // Reject unexpected trailing characters
            guard idx == len else { return nil }

            var tmStruct = tm()
            tmStruct.tm_year = Int32(year - 1900)
            tmStruct.tm_mon = Int32(month - 1)
            tmStruct.tm_mday = Int32(day)
            tmStruct.tm_hour = Int32(hour)
            tmStruct.tm_min = Int32(minute)
            tmStruct.tm_sec = Int32(min(second, 59))

            let epoch = timegm(&tmStruct)
            let extraLeapSec = second == 60 ? 1.0 : 0.0
            return Date(timeIntervalSince1970: Double(epoch - tzOffsetSeconds) + fracSeconds + extraLeapSec)
        }
    }

    @inline(__always)
    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            return isLeap ? 29 : 28
        default:
            return 0
        }
    }

    @inline(__always)
    private static func parseDigits(_ ptr: UnsafePointer<CChar>, offset: Int, count: Int) -> Int? {
        var value = 0
        for i in 0..<count {
            let ch = ptr[offset + i]
            guard ch >= 48 && ch <= 57 else { return nil }
            value = value * 10 + Int(ch - 48)
        }
        return value
    }
}
