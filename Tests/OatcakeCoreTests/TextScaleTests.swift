@testable import OatcakeCore
import Testing

/// View › Bigger Text and Smaller Text.
@Suite struct TextScaleTests {
    /// Each goes a step at a time and stops at the last, and a step up and one down is where you were.
    @Test func aStepAtATime() {
        let steps = TextScale.steps
        #expect(steps == steps.sorted() && steps.contains(1))
        for (smaller, bigger) in zip(steps, steps.dropFirst()) {
            #expect(TextScale.bigger(smaller) == bigger && TextScale.smaller(bigger) == smaller)
        }
        #expect(TextScale.bigger(steps.last!) == steps.last! && TextScale.smaller(steps.first!) == steps.first!)
    }

    /// A size that isn't one of the steps (edited by hand) goes to the next step either way, and is
    /// drawn no smaller or bigger than they go. One a rounding away from a step counts as that step.
    @Test func aSizeThatIsntAStep() {
        #expect(TextScale.bigger(1.2) == 1.3 && TextScale.smaller(1.2) == 1.15)
        #expect(TextScale.bigger(1.1499999) == 1.3 && TextScale.smaller(1.1500001) == 1)
        #expect(TextScale.bigger(9) == 1.6 && TextScale.smaller(0) == 0.85)
        #expect(TextScale.clamped(9) == 1.6 && TextScale.clamped(0) == 0.85 && TextScale.clamped(1.2) == 1.2)
    }
}
