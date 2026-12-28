// Search by meaning's index, kept up to date with the Meetings folder (#181), and what Settings ›
// Models says of it. The index itself is OatcakeCore's (MeaningIndex).

import Foundation
import OatcakeCore

@MainActor @Observable
final class MeaningIndexing {
    /// Where bringing the index up to date has got, for Settings › Models.
    enum Status: Equatable {
        case upToDate
        /// Meetings looked through so far, of those that needed it.
        case working(done: Int, of: Int)
        /// A call is being recorded: the rest waits until it ends.
        case waitingForCall
        case failed(String)
    }

    var status = Status.upToDate
    /// How many meetings the index has, once it has been looked at.
    var indexed: Int?
    /// Whether the model is on this Mac, as last looked at.
    var available = false

    /// Whether a call is being recorded. Nothing is worked out then, and the model's server isn't
    /// kept, unless related meetings use it: it would take memory and the processor from the recording.
    @ObservationIgnored var isRecording: @MainActor () -> Bool = { false }
    /// Whether the call's related meetings are being looked for (RelatedLookout): the server is theirs.
    @ObservationIgnored var relatedUseServer: @MainActor () -> Bool = { false }
    /// The Meetings folder and its meetings as last read.
    @ObservationIgnored var library: @MainActor () -> (meetings: Meetings, nodes: [TreeNode])? = { nil }

    @ObservationIgnored private let meaning: MeaningSearch
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The folder changed while the index was being brought up to date: it's looked at once more after.
    @ObservationIgnored private var again = false
    /// The index wasn't brought up to date (a call was being recorded, or the model's server
    /// failed): the half-minute check (tick) tries again, not before this.
    @ObservationIgnored private var owedFrom: Date?

    init(meaning: MeaningSearch = .shared) { self.meaning = meaning }

    /**
     * Brings the index up to date with the Meetings folder: after each read of it (a meeting saved,
     * edited, renamed, moved or deleted, in Oatcake or in Finder), at launch, and once the model
     * arrives. Only the meetings that changed are read, and only their new pieces worked out, so most
     * times it finds nothing to do. Not while a call is recorded.
     */
    func catchUp() {
        guard task == nil else {
            again = true
            return
        }
        guard !isRecording() else { return owe(now: true, waiting: true) }
        guard let (meetings, nodes) = library() else { return }
        task = Task {
            defer {
                task = nil
                if again {
                    again = false
                    catchUp()
                }
            }
            available = await meaning.isAvailable
            // Without the model nothing is worked out, but a meeting that has gone still goes.
            guard available else { return await meaning.index.leaveOutGone(meetings, meetings: nodes) }
            if indexed == nil { indexed = await meaning.index.count }
            do {
                try await meaning.update(meetings, meetings: nodes, progress: { done, of in
                    await MainActor.run { self.status = .working(done: done, of: of) }
                }, stopped: { await MainActor.run { self.isRecording() } })
                indexed = await meaning.index.count
                if isRecording() {
                    owe(now: true, waiting: true)
                } else {
                    status = .upToDate
                    owedFrom = nil
                }
            } catch {
                indexed = await meaning.index.count
                if isCancellation(error) || isRecording() { return owe(now: true, waiting: true) }
                logFailure(.models, "Bringing search by meaning up to date", error, once: true)
                // A server that couldn't be started or answered wrongly: tried again in ten minutes,
                // or at the folder's next change, rather than every half minute.
                status = .failed(explainModelError(error.localizedDescription))
                owe(now: false, waiting: false)
            }
        }
    }

    private func owe(now: Bool, waiting: Bool) {
        owedFrom = now ? Date() : Date().addingTimeInterval(600)
        if waiting { status = .waitingForCall }
    }

    /**
     * Every half minute (AppModel): during a call, stops what's under way, and the model's server
     * unless the call's related meetings use it (serverDuringCall); otherwise picks up what's owed,
     * and stops the server after ten minutes with nothing to do, as the language model's is.
     */
    func tick() async {
        if isRecording() {
            if let task {
                task.cancel()
                await task.value
            }
            await serverDuringCall(cards: relatedUseServer())
            return
        }
        if let owedFrom, Date() >= owedFrom { catchUp() }
        await ModelServer.embedding.stopIfIdle(for: 600)
    }

    /// The model has arrived: the index is made.
    func modelArrived() { catchUp() }
}
