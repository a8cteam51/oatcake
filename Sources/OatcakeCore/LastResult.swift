/**
 * What was last worked out, kept with what it was worked out from: asked again with the same, it's
 * given back rather than worked out again. For a view whose body runs again for things that don't
 * change what's worked out (an arrow key through the meeting list, a keystroke in a meeting): the
 * work is done again as soon as what it's from is different. A class, so a view can keep one in its
 * state and change it while it's drawn without that counting as a change to the view.
 */
public final class LastResult<Input: Equatable, Output> {
    private var last: (input: Input, output: Output)?

    public init() {}

    /// `work(input)`, or what it gave last time if `input` is the same as it was then. `work` must
    /// read nothing but `input`, so the same input always gives the same.
    public func callAsFunction(_ input: Input, _ work: (Input) -> Output) -> Output {
        if let last, last.input == input { return last.output }
        let output = work(input)
        last = (input, output)
        return output
    }
}
