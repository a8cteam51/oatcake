import Foundation
@testable import OatcakeCore
import Testing

/// Who else is coming to a call.
@Suite struct AttendeesTests {
    private func event(_ attendees: [CalendarEvent.Attendee]) -> CalendarEvent {
        CalendarEvent(id: "e1", title: "Weekly sync", start: "2026-11-18T10:00:00Z", end: "2026-11-18T10:30:00Z", allDay: false, attendees: attendees)
    }

    private func names(_ attendees: [CalendarEvent.Attendee], myName: String = "John Smith", gravatar: [String: String] = [:]) -> [String] {
        otherAttendees(event(attendees), myName: myName, names: gravatar).map { attendeeName($0, names: gravatar) }
    }

    /// Not you (by your whole name or your first name, in any case), not anyone who declined, not a room.
    @Test func leavesOutYouDeclinesAndRooms() {
        let invite = [CalendarEvent.Attendee(name: "John Smith", email: "john@example.com"),
                      CalendarEvent.Attendee(name: "Jane Doe", email: "jane@example.com"),
                      CalendarEvent.Attendee(name: "Joe Bloggs", email: "joe@example.com", declined: true),
                      CalendarEvent.Attendee(name: "Room 4", email: "room4@example.com", resource: true),
                      CalendarEvent.Attendee(name: "Richard Roe", email: "richard@example.com", declined: false, resource: false)]
        #expect(names(invite) == ["Jane Doe", "Richard Roe"])
        #expect(names([CalendarEvent.Attendee(name: "john", email: "j@example.com"), CalendarEvent.Attendee(name: "JOHN SMITH", email: "js@example.com")]) == [])
        // Another John, by his whole name, is someone else.
        #expect(names([CalendarEvent.Attendee(name: "John Doe", email: "jd@example.com")]) == ["John Doe"])
        // No name of your own set: everyone with a name.
        #expect(names(invite, myName: "") == ["John Smith", "Jane Doe", "Richard Roe"])
        #expect(names([]) == [])
    }

    /// Each name once, whatever its case; an invite with only an address goes by Gravatar's name for
    /// it, or one made from the address.
    @Test func eachNameOnce() {
        let invite = [CalendarEvent.Attendee(name: "Jane Doe", email: "jane@example.com"),
                      CalendarEvent.Attendee(name: "jane doe", email: "jane.doe@example.org"),
                      CalendarEvent.Attendee(name: nil, email: "jane.doe@example.com"),
                      CalendarEvent.Attendee(name: nil, email: "j.s@example.com"),
                      CalendarEvent.Attendee(name: "", email: "ivan@example.com")]
        #expect(names(invite) == ["Jane Doe", "J S", "Ivan"])
        #expect(names(invite, gravatar: ["j.s@example.com": "Jane Smith", "ivan@example.com": "Иван Петров"]) == ["Jane Doe", "Jane Smith", "Иван Петров"])
        // Gravatar's name for you is you.
        #expect(names([CalendarEvent.Attendee(name: nil, email: "me@example.com")], gravatar: ["me@example.com": "John Smith"]) == [])
    }
}
