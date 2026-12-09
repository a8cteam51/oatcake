import Foundation
@testable import OatcakeCore
import Testing

/// The letters on someone's avatar.
@Suite struct InitialsTests {
    /// The first and last words' first letters, or one letter for one word, in capitals.
    @Test func firstAndLast() {
        #expect(initials("Jane Doe") == "JD")
        #expect(initials("jane doe") == "JD")
        #expect(initials("Jane Mary Doe") == "JD")
        #expect(initials("Jane") == "J")
        #expect(initials("  Jane   Doe  ") == "JD")
        // A word's first letter or digit, past what's in front of it.
        #expect(initials("“Jane” O’Doe") == "JO")
        #expect(initials("2nd floor") == "2F")
        #expect(initials("🎉 Party") == "P")
    }

    /// Not what's in brackets after the name, or a suffix.
    @Test func bracketsAndSuffixes() {
        #expect(initials("Jane Doe (Acme)") == "JD")
        #expect(initials("Jane (Acme) Doe") == "JD")
        #expect(initials("John Smith Jr.") == "JS")
        #expect(initials("John Smith III") == "JS")
        #expect(initials("John Smith, Sr") == "JS")
        // A bracket that isn't closed is a word like any other.
        #expect(initials("Jane Doe (Acme") == "JA")
        // Nothing but brackets, or nothing: no letter to take.
        #expect(initials("(Acme)") == "?")
        #expect(initials("") == "?")
        #expect(initials("   ") == "?")
    }

    /// Letters beyond the Latin alphabet are taken as they are.
    @Test func otherAlphabets() {
        #expect(initials("Иван Петров") == "ИП")
        #expect(initials("Ζωή Παππά") == "ΖΠ")
        #expect(initials("佐藤 花子") == "佐花")
        #expect(initials("李小龍") == "李")
        #expect(initials("José Ñúñez") == "JÑ")
        #expect(initials("éva") == "É")
    }

    /// A voice not yet named shows its number; the other labels that aren't a person (grey in the app)
    /// are read like names.
    @Test func labels() {
        #expect(initials("Voice 2") == "2")
        #expect(initials("Voice 12") == "1")
        #expect(initials("Several people") == "SP")
        #expect(initials("Call audio") == "CA")
        #expect(initials("Unknown") == "U")
        // Someone whose name starts with the word is a person, read like anyone.
        #expect(initials("Voiceover team") == "VT")
    }
}
