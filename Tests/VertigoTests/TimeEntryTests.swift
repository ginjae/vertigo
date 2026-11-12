import Testing
@testable import Vertigo

struct TimeEntryTests {
    @Test func durationEntrySnapsToQuarterHoursWithinSupportedBounds() {
        for (text, expected) in [("0", 15), ("1", 15), ("15", 15), ("22", 15), ("23", 30),
                                 ("90", 90), ("720", 720), ("9999", 720)] {
            #expect(TimeEntry.duration(from: text) == expected)
        }
        for text in ["", "abc", "-15", "1:30", "999999999999999999999999999"] {
            #expect(TimeEntry.duration(from: text) == nil)
        }
    }

    @Test func clockEntryAcceptsHoursCompactTimesAndColonTimes() {
        for (text, expected) in [("9", 540), ("09", 540), ("930", 570), ("0930", 570),
                                 ("9:30", 570), ("09:08", 555), ("0000", 0), ("23:45", 1425), ("23:59", 1425)] {
            #expect(TimeEntry.start(from: text) == expected)
        }
    }

    @Test func quickEntryReadsTrailingTimeAndDuration() {
        typealias Result = QuickEntry.Result
        for (text, expected) in [
            ("회의 14:00 1시간", Result(title: "회의", duration: 60, startMinute: 840)),
            ("회의 1시간 14:00", Result(title: "회의", duration: 60, startMinute: 840)),
            ("주간  회의   9:30", Result(title: "주간 회의", duration: nil, startMinute: 570)),
            ("운동 45분", Result(title: "운동", duration: 45, startMinute: nil)),
            ("글쓰기 1시간 30분", Result(title: "글쓰기", duration: 90, startMinute: nil)),
            ("글쓰기 1시간30분 23:45", Result(title: "글쓰기", duration: 90, startMinute: 1425)),
            ("긴 작업 12시간", Result(title: "긴 작업", duration: 720, startMinute: nil)),
            ("14:00 회의 30분", Result(title: "14:00 회의", duration: 30, startMinute: nil)),
        ] {
            #expect(QuickEntry.parse(text) == expected, "\(text)")
        }
        // Only the last word of each kind counts; an earlier one stays part of the name.
        #expect(QuickEntry.parse("회의 30분 45분") == Result(title: "회의 30분", duration: 45, startMinute: nil))
    }

    @Test func quickEntryLeavesAnythingItCannotStoreExactlyInTheTitle() {
        for text in ["회의", "14:00", "45분", "명상 5분", "회의 14:10", "회의 24:00", "회의 9:5", "회의 14:00:00",
                     "컵라면 3분", "긴 작업 13시간", "회의 14:00 20분", "기분", "산책 30 분",
                     "큰 수 999999999999999999999시간", "넘침 153722867280912931시간"] {
            #expect(QuickEntry.parse(text) == QuickEntry.Result(title: text), "\(text)")
        }
        #expect(QuickEntry.parse("  앞뒤 공백  ") == QuickEntry.Result(title: "앞뒤 공백"))
        #expect(QuickEntry.parse("").title.isEmpty)
    }

    @Test func invalidAndIncompleteClockEntriesNeverProduceASchedule() {
        for text in ["", ":", "09:", ":30", "9:30:00", "24:00", "23:60", "2400", "9:75", "-1", "abc",
                     "999999999999999999999999999"] {
            #expect(TimeEntry.start(from: text) == nil)
        }
    }
}
