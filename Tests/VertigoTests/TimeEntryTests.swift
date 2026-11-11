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

    @Test func invalidAndIncompleteClockEntriesNeverProduceASchedule() {
        for text in ["", ":", "09:", ":30", "9:30:00", "24:00", "23:60", "2400", "9:75", "-1", "abc",
                     "999999999999999999999999999"] {
            #expect(TimeEntry.start(from: text) == nil)
        }
    }
}
