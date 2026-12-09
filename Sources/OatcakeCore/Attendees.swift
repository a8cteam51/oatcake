// Who else is coming to a call, as Record a call lists them and a recording keeps them for naming voices.

import Foundation

/// The other people coming to an event: not you, not anyone who declined, not rooms, and each name
/// once. Names are as attendeeName gives them, with Gravatar's (`names`) for invites that only had an address.
public func otherAttendees(_ event: CalendarEvent, myName: String, names: [String: String] = [:]) -> [CalendarEvent.Attendee] {
    let me = myName.lowercased()
    let first = me.split(separator: " ").first.map(String.init) ?? me
    var seen = Set<String>()
    return event.attendees.filter {
        let n = attendeeName($0, names: names).lowercased()
        return $0.declined != true && $0.resource != true && n != me && n != first && seen.insert(n).inserted
    }
}
