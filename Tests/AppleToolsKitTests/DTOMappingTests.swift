import EventKit
import XCTest
@testable import AppleToolsKit

/// Exercises the EventKit → DTO mapping without reading any real data.
/// Objects are constructed in memory and never saved, so no TCC grant and no
/// live calendar are involved.
final class DTOMappingTests: XCTestCase {
    private let zone = TimeZone(identifier: "Asia/Shanghai")!
    private let formatter = DateFormatting(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

    private func date(_ text: String, dateOnlyDefault: DateOnlyDefault = .startOfDay) throws -> Date {
        try DateInput.parse(text, timeZone: zone, dateOnlyDefault: dateOnlyDefault)
    }

    // MARK: - Events

    func testEventMapping() throws {
        let store = EKEventStore()
        let service = CalendarService(store: store, formatter: formatter)

        let event = EKEvent(eventStore: store)
        event.title = "Standup"
        event.startDate = try date("2026-12-04 10:00")
        event.endDate = try date("2026-12-04 10:30")
        event.isAllDay = false
        event.notes = "agenda"
        event.location = "Room 1"
        event.url = URL(string: "https://example.com/e")
        event.addAlarm(EKAlarm(relativeOffset: -600))

        let dto = service.dto(event)
        XCTAssertEqual(dto.title, "Standup")
        XCTAssertEqual(dto.start, "2026-12-04T10:00:00+08:00")
        XCTAssertEqual(dto.end, "2026-12-04T10:30:00+08:00")
        XCTAssertFalse(dto.allDay)
        XCTAssertEqual(dto.notes, "agenda")
        XCTAssertEqual(dto.location, "Room 1")
        XCTAssertEqual(dto.url, "https://example.com/e")
        XCTAssertEqual(dto.status, "none")
        XCTAssertEqual(dto.availability, "not_supported")
        XCTAssertEqual(dto.calendar.id, "")
        XCTAssertEqual(dto.alarms.count, 1)
        XCTAssertEqual(dto.alarms.first?.relativeSeconds, -600)
        XCTAssertTrue(dto.attendees.isEmpty)
    }

    func testAllDayEventReportsInclusiveLastDay() throws {
        let store = EKEventStore()
        let service = CalendarService(store: store, formatter: formatter)

        let event = EKEvent(eventStore: store)
        event.title = "Trip"
        event.startDate = try date("2026-12-04")
        event.endDate = try date("2026-12-05")
        event.isAllDay = true

        let dto = service.dto(event)
        XCTAssertTrue(dto.allDay)
        XCTAssertEqual(dto.start, "2026-12-04")
        XCTAssertEqual(dto.end, "2026-12-04", "end must be the last included day")
    }

    func testMultiDayAllDayEvent() throws {
        let store = EKEventStore()
        let service = CalendarService(store: store, formatter: formatter)

        let event = EKEvent(eventStore: store)
        event.title = "Conference"
        event.startDate = try date("2026-12-04")
        event.endDate = try date("2026-12-07") // exclusive: covers 4, 5, 6
        event.isAllDay = true

        let dto = service.dto(event)
        XCTAssertEqual(dto.start, "2026-12-04")
        XCTAssertEqual(dto.end, "2026-12-06")
    }

    // MARK: - Reminders

    func testReminderMapping() throws {
        let store = EKEventStore()
        let service = RemindersService(store: store, formatter: formatter)

        let reminder = EKReminder(eventStore: store)
        reminder.title = "Pay rent"
        reminder.notes = "transfer"
        reminder.priority = 5
        reminder.url = URL(string: "https://example.com/pay")
        reminder.dueDateComponents = RemindersService.dueComponents(
            try date("2026-12-05"),
            allDay: true
        )
        reminder.isCompleted = true
        reminder.completionDate = try date("2026-12-03 09:00")

        let dto = service.dto(reminder)
        XCTAssertEqual(dto.title, "Pay rent")
        XCTAssertEqual(dto.notes, "transfer")
        XCTAssertEqual(dto.priority, 5)
        XCTAssertEqual(dto.url, "https://example.com/pay")
        XCTAssertEqual(dto.due, "2026-12-05")
        XCTAssertEqual(dto.dueAllDay, true)
        XCTAssertTrue(dto.completed)
        XCTAssertEqual(dto.completionDate, "2026-12-03T09:00:00+08:00")
        XCTAssertTrue(dto.alarms.isEmpty)
    }

    func testTimedReminderDue() throws {
        let store = EKEventStore()
        let service = RemindersService(store: store, formatter: formatter)

        let reminder = EKReminder(eventStore: store)
        reminder.title = "Call"
        reminder.dueDateComponents = RemindersService.dueComponents(
            try date("2026-12-05 18:30"),
            allDay: false
        )

        let dto = service.dto(reminder)
        XCTAssertEqual(dto.due, "2026-12-05T18:30:00+08:00")
        XCTAssertEqual(dto.dueAllDay, false)
        XCTAssertFalse(dto.completed)
    }

    func testReminderWithoutDueDate() throws {
        let store = EKEventStore()
        let service = RemindersService(store: store, formatter: formatter)

        let reminder = EKReminder(eventStore: store)
        reminder.title = "Someday"

        let dto = service.dto(reminder)
        XCTAssertNil(dto.due)
        XCTAssertNil(dto.dueAllDay)
    }

    // MARK: - Date components

    func testDueComponentsDayPrecisionOmitsTime() {
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        let allDay = RemindersService.dueComponents(due, allDay: true)
        XCTAssertNil(allDay.hour)
        XCTAssertNil(allDay.minute)
        XCTAssertNotNil(allDay.year)

        let timed = RemindersService.dueComponents(due, allDay: false)
        XCTAssertNotNil(timed.hour)
        XCTAssertNotNil(timed.minute)
    }

    func testDueComponentsRoundTrip() throws {
        let due = try date("2026-12-05 18:30")
        let components = RemindersService.dueComponents(due, allDay: false)
        let restored = try XCTUnwrap(RemindersService.date(from: components))
        XCTAssertEqual(Int(restored.timeIntervalSince1970), Int(due.timeIntervalSince1970))
    }
}
