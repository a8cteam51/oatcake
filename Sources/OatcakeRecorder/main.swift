// Records a meeting as two tracks: the microphone (you) and everything the Mac
// plays but Oatcake itself (everyone else), captured with a Core Audio process tap.
//
// Usage: oatcake-recorder --out <dir> --ask <socket>   record until SIGINT or SIGTERM
//        oatcake-recorder --list-inputs               print the input devices as JSON
// Writes 16 kHz mono PCM16 to <dir>/mic.pcm and <dir>/system.pcm, status.json
// once a second, and meta.json on stop. Looks at <dir>/mic.json every second for the
// chosen input, so it can be changed mid-call, and at <dir>/pause.json five times a
// second (reading each only when it has changed): while that says paused, the audio
// that arrives is thrown away and nothing is written to either track. A sleep pauses
// the recording as if Pause had been pressed as the Mac went to sleep, and it writes
// pause.json to say so, as Oatcake does: it stays paused until Oatcake says to carry
// on. The files' names and shapes are RecorderContract's, which Oatcake reads them with.
//
// It records only for Oatcake: before anything is captured it asks, on the socket it
// was given, whether Oatcake wants this recording, having checked by code signature
// that it is Oatcake at the other end (RecorderGate). It stops by itself when its
// folder is deleted, when the disk is almost full or can't take any more, and when
// Oatcake has been gone for ten minutes (RecorderWatch decides).
//
// The system-audio tap is adapted from OpenWhispr's macos-audio-tap.swift
// (MIT, Copyright (c) 2024 OpenWhispr Team). See THIRD_PARTY_NOTICES.md.

import AVFoundation
import CoreAudio
import Foundation
import RecorderContract
import Security

let sampleRate = Double(recorderSampleRate)
let targetFormat = AVAudioFormat(
    commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true)!

/// A track's file.
final class TrackFile: TrackOutput {
    private let handle: FileHandle

    init(path: String) throws {
        FileManager.default.createFile(atPath: path, contents: nil)
        handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
    }

    func write(_ data: Data) throws { try handle.write(contentsOf: data) }
    func close() { try? handle.close() }
}

/**
 * A track: what its captures hand over (TrackFeed), converted to 16 kHz mono PCM16 on the writer
 * queue for its TrackWriter, which keeps it lined up. The main queue starts captures on it and reads
 * how it's going; only the writer queue drains it.
 */
final class Track: @unchecked Sendable {
    let feed: TrackFeed<AVAudioFormat>
    var writer: TrackWriter { feed.writer }
    // The writer queue's own.
    private var converter: AVAudioConverter?
    private var doubtSaidAt = Date.distantPast

    /// `asleep`: SleepClock.asleep as the recording starts, which a sleep is looked for from.
    init(path: String, asleep: Double) throws {
        feed = TrackFeed(writer: TrackWriter(output: try TrackFile(path: path)), asleep: asleep)
    }

    /// A capture is starting in `format`: its IO block hands over the first buffer of each cycle
    /// with the producer this returns.
    func begin(_ format: AVAudioFormat) -> ChunkProducer {
        let kept = format.firstBuffer
        return feed.begin(kept, sampleRate: kept.sampleRate, channels: kept.isInterleaved ? Int(kept.channelCount) : 1,
                          bytesPerFrame: Int(kept.streamDescription.pointee.mBytesPerFrame))
    }

    /// When audio last arrived from the capture, kept or not: it's alive while it comes, whatever the
    /// writer is doing.
    var lastArrival: Date? { feed.lastArrival.map { HostMoment.now.date(of: $0) } }

    /// The writer queue: converts and writes everything waiting. Says whether the capture's format
    /// should be looked at now, at most four times a second.
    func drain(at now: HostMoment) -> Bool {
        let doubt = feed.drain(at: now) { _, format, audio, emit in convert(audio, from: format, to: emit) }
        guard doubt, now.date.timeIntervalSince(doubtSaidAt) >= 0.25 || now.date < doubtSaidAt else { return false }
        doubtSaidAt = now.date
        return true
    }

    private func convert(_ audio: UnsafeRawBufferPointer, from format: AVAudioFormat, to emit: (UnsafeBufferPointer<Int16>) -> Void) {
        if converter == nil || converter!.inputFormat != format {
            converter = AVAudioConverter(from: format, to: targetFormat)
            converter?.downmix = true  // multi-mic arrays: mix every channel into the mono track
        }
        guard let converter, let data = audio.baseAddress else { return }
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
            mNumberChannels: format.isInterleaved ? format.channelCount : 1, mDataByteSize: UInt32(audio.count), mData: UnsafeMutableRawPointer(mutating: data)))
        withUnsafeMutablePointer(to: &list) { list in
            guard let source = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list, deallocator: nil) else { return }
            let capacity = AVAudioFrameCount(
                ceil(Double(source.frameLength) * sampleRate / max(source.format.sampleRate, 1))) + 32
            guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

            var provided = false
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, outStatus in
                if provided {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return source
            }
            guard error == nil, status == .haveData || status == .inputRanDry,
                  let samples = output.int16ChannelData?[0] else { return }
            emit(UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
        }
    }
}

extension AVAudioFormat {
    /// What the first buffer of a cycle in this format holds: all of it, unless its channels come in
    /// a buffer each, when it's the first channel. Only the first buffer is kept (ChunkProducer).
    var firstBuffer: AVAudioFormat {
        guard !isInterleaved, channelCount > 1 else { return self }
        var description = streamDescription.pointee
        description.mChannelsPerFrame = 1
        return AVAudioFormat(streamDescription: &description) ?? self
    }
}

extension ChunkProducer {
    /// From an IO block, on Core Audio's IO thread: only copying, and no Objective-C.
    func put(_ buffer: AudioBuffer, _ stamp: UnsafePointer<AudioTimeStamp>) {
        let time = stamp.pointee
        put(UnsafeRawBufferPointer(start: buffer.mData, count: Int(buffer.mDataByteSize)), channels: Int(buffer.mNumberChannels),
            sampleTime: time.mFlags.contains(.sampleTimeValid) ? time.mSampleTime : nil,
            hostTime: time.mFlags.contains(.hostTimeValid) ? time.mHostTime : nil, arrived: mach_absolute_time())
    }
}

/// Everything the Mac plays, via a global process tap on an aggregate device. On macOS 26 and later
/// what Oatcake plays (a past meeting, listened to during a call) is left out.
/// Checked once a second, as the microphone is: it's started again when its audio stops arriving
/// or its format changes (headphones connected), with the time that took filled with silence, so the
/// call stays lined up with your track. (A sleep pauses the recording, so nothing is filled for it:
/// TrackFeed.drain.) A change of format is looked at the moment Core Audio says so, too (PropertyWatch).
final class SystemAudioCapture: @unchecked Sendable {
    private let track: Track
    private var tapID = AudioObjectID(0)
    private var deviceID = AudioObjectID(0)
    private var procID: AudioDeviceIOProcID?
    private var format: AVAudioFormat?
    private var startedAt = Date.distantPast
    private var watches: [PropertyWatch] = []
    private var lastNoticed = Date.distantPast
    private var leavingOutOatcake = true

    init(track: Track) { self.track = track }

    /// Whether it was started again. Each start hands over its audio as a new generation, which the
    /// writer lines up by the clock (TrackFeed.drain).
    @discardableResult func check() -> Bool {
        let changed = procID != nil && tapFormat() != format
        guard CaptureCheck.needsRestart(running: procID != nil, changed: changed, startedAt: startedAt,
                                        lastBuffer: track.lastArrival, now: HostMoment.now.date) else { return false }
        leavingOutOatcake = CaptureCheck.leavesOutOatcake(leavingOutOatcake, running: procID != nil, changed: changed, heard: track.lastArrival != nil)
        stop()
        do {
            try start()
        } catch {
            stop()  // the next check tries again
        }
        return true
    }

    /// Core Audio says the format may have changed, or the buffers suggest it.
    func formatMayHaveChanged() {
        if CaptureCheck.looksAtOnce(lastRestart: lastNoticed, now: Date()), check() { lastNoticed = Date() }
    }

    /// The format the tap delivers in now; nil if it can't be read.
    private func tapFormat() -> AVAudioFormat? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard tapID != 0, AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &asbd) == noErr else { return nil }
        return AVAudioFormat(streamDescription: &asbd)
    }

    func start() throws {
        do {
            try startTap()
        } catch where leavingOutOatcake {
            // Whatever went wrong, it's tried without leaving anything out, and stays so if that's what helps.
            leavingOutOatcake = false
            stop()
            do {
                try startTap()
            } catch {
                leavingOutOatcake = true
                throw error
            }
        }
    }

    private func startTap() throws {
        let description = CATapDescription()
        description.name = "oatcake-recorder"
        description.uuid = UUID()
        description.processes = []  // exclusive + empty = every process, but those named below
        description.isExclusive = true
        // By name rather than by its process: Oatcake can quit and be opened again during a call, has no
        // audio process until it plays something, and gives its number up to the next app when it goes,
        // which would then be left out in its place. macOS follows the name through all of that. Before
        // macOS 26 there's no naming it, and what it plays is recorded.
        if leavingOutOatcake, #available(macOS 26.0, *) {
            description.bundleIDs = [ProgramName.appBundle]
            description.isProcessRestoreEnabled = true
        }
        description.isMono = true
        description.isMixdown = true
        description.isPrivate = true
        description.muteBehavior = .unmuted

        try OatcakeRecorder.check(AudioHardwareCreateProcessTap(description, &tapID), "create process tap")

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyUID, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try OatcakeRecorder.check(withUnsafeMutablePointer(to: &uid) {
            AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, $0)
        }, "read tap UID")
        guard let tapUID = uid?.takeRetainedValue() as String? else { throw RecorderError("tap has no UID") }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "oatcake-recorder",
            kAudioAggregateDeviceUIDKey: "oatcake-recorder.\(UUID().uuidString)",
            kAudioAggregateDeviceSubDeviceListKey: [],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID]],
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
        ]
        try OatcakeRecorder.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &deviceID), "create aggregate device")

        // Listened to before the format is read, so a change from then on can't go unheard.
        watches = [PropertyWatch(tapID, PropertyWatch.tapFormat) { [weak self] in self?.formatMayHaveChanged() },
                   PropertyWatch(deviceID, PropertyWatch.deviceFormat) { [weak self] in self?.formatMayHaveChanged() }]
        guard let format = tapFormat() else { throw RecorderError("couldn’t read the tap’s format") }

        let producer = track.begin(format)
        let buffers = format.isInterleaved ? 1 : Int(format.channelCount)
        // Called straight on Core Audio's IO thread, which it only copies on (TrackFeed).
        try OatcakeRecorder.check(AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, nil) { _, input, inputTime, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            // The tap is mono: one buffer. Any other number isn't the format it was started with.
            guard list.count == buffers, let first = list.first else {
                producer.leaveOut(arrived: mach_absolute_time())
                return
            }
            producer.put(first, inputTime)
        }, "create IO proc")

        try OatcakeRecorder.check(AudioDeviceStart(deviceID, procID), "start aggregate device")
        self.format = format
        startedAt = HostMoment.now.date
    }

    func stop() {
        watches.forEach { $0.remove() }
        watches = []
        if deviceID != 0 { AudioDeviceStop(deviceID, procID) }
        if let procID { AudioDeviceDestroyIOProcID(deviceID, procID) }
        if deviceID != 0 { AudioHardwareDestroyAggregateDevice(deviceID) }
        if tapID != 0 { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        deviceID = 0
        tapID = 0
        format = nil
    }
}

// MARK: - Changes of format

/// Core Audio property listeners on one object, each calling `changed` on the main queue, until removed.
final class PropertyWatch {
    /// The format a process tap delivers in.
    static let tapFormat = [address(kAudioTapPropertyFormat)]
    /// A device's rate and the shape of its input streams.
    static let deviceFormat = [address(kAudioDevicePropertyNominalSampleRate),
                               address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput),
                               address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput)]
    private let object: AudioObjectID
    private var listening: [AudioObjectPropertyAddress] = []
    private let block: AudioObjectPropertyListenerBlock

    init(_ object: AudioObjectID, _ properties: [AudioObjectPropertyAddress], changed: @escaping @MainActor () -> Void) {
        self.object = object
        block = { _, _ in MainActor.assumeIsolated { changed() } }
        for var property in properties where AudioObjectHasProperty(object, &property)
            && AudioObjectAddPropertyListenerBlock(object, &property, .main, block) == noErr {
            listening.append(property)
        }
    }

    func remove() {
        for var property in listening { AudioObjectRemovePropertyListenerBlock(object, &property, .main, block) }
        listening = []
    }
}

// MARK: - Input devices

struct InputDevice {
    let id: AudioDeviceID
    let uid: String
    let name: String
}

private func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
    -> AudioObjectPropertyAddress
{
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

private func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var where_ = address(selector)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &where_, 0, nil, &size, $0) }
    guard status == noErr else { return nil }
    return value?.takeRetainedValue() as String?
}

/// Every device with an input stream, in the order macOS lists them.
func inputDevices() -> [InputDevice] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var devices = address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &devices, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(system, &devices, 0, nil, &size, &ids) == noErr else { return [] }
    return ids.compactMap { id in
        var streams = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
        var streamSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr, streamSize > 0,
              let uid = stringProperty(id, kAudioDevicePropertyDeviceUID), !uid.hasPrefix("oatcake-recorder"),
              let name = stringProperty(id, kAudioObjectPropertyName)
        else { return nil }
        return InputDevice(id: id, uid: uid, name: name)
    }
}

func defaultInputDevice() -> AudioDeviceID {
    var where_ = address(kAudioHardwarePropertyDefaultInputDevice)
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &where_, 0, nil, &size, &id)
    return id
}

/// The device's first input stream, which is the one recorded; nil if it has none right now.
func firstInputStream(_ id: AudioDeviceID) -> AudioStreamID? {
    var streams = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &size) == noErr, size > 0 else { return nil }
    var ids = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
    guard AudioObjectGetPropertyData(id, &streams, 0, nil, &size, &ids) == noErr else { return nil }
    return ids.first
}

/// The format the device delivers its first input stream in, or nil if it has none right now.
func inputFormat(_ id: AudioDeviceID) -> AVAudioFormat? {
    guard let stream = firstInputStream(id) else { return nil }
    var virtual = address(kAudioStreamPropertyVirtualFormat)
    var asbd = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    guard AudioObjectGetPropertyData(stream, &virtual, 0, nil, &size, &asbd) == noErr, asbd.mSampleRate > 0 else { return nil }
    // AVAudioFormat needs a layout for more than two channels; they're mixed down to mono later.
    let layout = asbd.mChannelsPerFrame > 2
        ? AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | asbd.mChannelsPerFrame)
        : nil
    return AVAudioFormat(streamDescription: &asbd, channelLayout: layout)
}

/// The chosen input, or the Mac's current input when none is chosen or the chosen one is
/// unplugged. check() runs every second and restarts capture whenever the device it should be
/// on changes, its format changes, or audio stops arriving, so the recording carries on through
/// headphones connecting, a mic being unplugged, or a change of input in System Settings. A change
/// of the device's format (a Bluetooth headset going over to its call mode, a new rate) is looked
/// at the moment Core Audio says so, too, and a buffer that doesn't fit the format is never read.
///
/// Reads the device directly through Core Audio rather than AVAudioEngine: AVAudioEngine throws
/// Objective-C exceptions (which Swift can't catch) when a device changes format mid-setup, and
/// one of those crashed a recording on 2026-11-05 as Bluetooth headphones switched modes.
final class MicCapture: @unchecked Sendable {
    private let track: Track
    private var deviceID = AudioDeviceID(0)
    private var procID: AudioDeviceIOProcID?
    private var format: AVAudioFormat?
    private var startedAt = Date.distantPast
    private var watches: [PropertyWatch] = []
    private var lastNoticed = Date.distantPast
    /// Device UID from mic.json; nil follows the Mac's input.
    var wanted: String?
    private(set) var device: InputDevice?

    init(track: Track) { self.track = track }

    /// Whether it was started again. Each start hands over its audio as a new generation, which the
    /// writer lines up by the clock (TrackFeed.drain).
    @discardableResult func check() -> Bool {
        let devices = inputDevices()
        let fallback = defaultInputDevice()
        let target = devices.first { $0.uid == wanted } ?? devices.first { $0.id == fallback }
        let changed = procID != nil && (inputFormat(deviceID) != format || target?.uid != device?.uid)
        guard CaptureCheck.needsRestart(running: procID != nil, changed: changed, startedAt: startedAt,
                                        lastBuffer: track.lastArrival, now: HostMoment.now.date) else { return false }
        restart(on: target)
        return true
    }

    /// Core Audio says the format may have changed, or the buffers suggest it.
    func formatMayHaveChanged() {
        if CaptureCheck.looksAtOnce(lastRestart: lastNoticed, now: Date()), check() { lastNoticed = Date() }
    }

    private func restart(on target: InputDevice?) {
        stop()
        guard let target else { return }  // the next check tries again
        // Listened to before the format is read, so a change from then on can't go unheard.
        watches = [PropertyWatch(target.id, PropertyWatch.deviceFormat) { [weak self] in self?.formatMayHaveChanged() }]
        if let stream = firstInputStream(target.id) {
            watches.append(PropertyWatch(stream, [address(kAudioStreamPropertyVirtualFormat)]) { [weak self] in self?.formatMayHaveChanged() })
        }
        guard let format = inputFormat(target.id) else {
            stop()
            return
        }
        let producer = track.begin(format)
        var proc: AudioDeviceIOProcID?
        // Called straight on Core Audio's IO thread, which it only copies on (TrackFeed).
        let created = AudioDeviceCreateIOProcIDWithBlock(&proc, target.id, nil) { _, input, inputTime, _, _ in
            // One buffer per input stream; record the first.
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = buffers.first, first.mDataByteSize > 0 else { return }
            producer.put(first, inputTime)
        }
        guard created == noErr, let proc else {
            stop()
            return
        }
        guard AudioDeviceStart(target.id, proc) == noErr else {
            AudioDeviceDestroyIOProcID(target.id, proc)
            stop()
            return
        }
        deviceID = target.id
        procID = proc
        self.format = format
        device = target
        startedAt = HostMoment.now.date
    }

    func stop() {
        watches.forEach { $0.remove() }
        watches = []
        if let procID {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
        }
        procID = nil
        deviceID = 0
        format = nil
        device = nil
    }
}

struct RecorderError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func check(_ status: OSStatus, _ what: String) throws {
    guard status == noErr else { throw RecorderError("\(what) failed (OSStatus \(status))") }
}

private let jsonEncoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return encoder
}()

func writeJSON<T: Encodable>(_ value: T, to path: String) {
    guard let data = try? jsonEncoder.encode(value) else { return }
    try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
}

// MARK: - Who's asking

/// This program's own designated requirement, as text: who signed it.
func ownRequirement() -> String? {
    var me: SecCode?
    var staticCode: SecStaticCode?
    var requirement: SecRequirement?
    var text: CFString?
    guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
          SecCodeCopyStaticCode(me, [], &staticCode) == errSecSuccess, let staticCode,
          SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess, let requirement,
          SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else { return nil }
    return text as String
}

/**
 * Asks whoever is listening on `socketPath` whether a recording into `dir` is wanted, and believes
 * the answer only if that program's code signature meets `requirement` (it is Oatcake, signed with
 * this recorder's certificate). The check is on the process at the other end of the connection, as
 * the system identifies it, so it can't be faked by what's sent or by reusing a process ID.
 */
func oatcakeWants(_ dir: String, askingAt socketPath: String, requirement: String) -> Bool {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var timeout = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let path = Array(socketPath.utf8)
    let room = MemoryLayout.size(ofValue: address.sun_path)
    guard path.count < room else { return false }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard connected == 0 else { return false }

    // Who is it? The system's own token for the process holding the other end.
    var token = audit_token_t()
    var tokenSize = socklen_t(MemoryLayout<audit_token_t>.size)
    guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &tokenSize) == 0 else { return false }
    let tokenData = withUnsafeBytes(of: &token) { Data($0) }
    var peer: SecCode?
    var wanted: SecRequirement?
    guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: tokenData] as CFDictionary, [], &peer) == errSecSuccess, let peer,
          SecRequirementCreateWithString(requirement as CFString, [], &wanted) == errSecSuccess, let wanted,
          SecCodeCheckValidity(peer, [], wanted) == errSecSuccess else { return false }
    // And it has to be signed for the hardened runtime: a copy that isn't can have another program's
    // code loaded into it, and then it isn't only Oatcake that's answering.
    var peerOnDisk: SecStaticCode?
    var signing: CFDictionary?
    guard SecCodeCopyStaticCode(peer, [], &peerOnDisk) == errSecSuccess, let peerOnDisk,
          SecCodeCopySigningInformation(peerOnDisk, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
          let flags = (signing as? [String: Any])?[kSecCodeInfoFlags as String] as? UInt32,
          flags & SecCodeSignatureFlags.runtime.rawValue != 0 else { return false }

    let question = Array((dir + "\n").utf8)
    guard question.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == question.count else { return false }
    var reply = [UInt8](repeating: 0, count: 16)
    let got = read(fd, &reply, reply.count)
    guard got > 0 else { return false }
    return String(decoding: reply[..<got], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == RecorderGate.yes
}

func requestMicAccess() -> Bool {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized: return true
    case .notDetermined:
        let done = DispatchSemaphore(value: 0)
        AVCaptureDevice.requestAccess(for: .audio) { _ in done.signal() }
        done.wait()
        // Asked again rather than carried across from the answer's own thread.
        return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    default: return false
    }
}

// MARK: - Main

let args = CommandLine.arguments
if args.contains("--list-inputs") {
    let current = defaultInputDevice()
    let list = inputDevices().map { ["uid": $0.uid, "name": $0.name, "isDefault": $0.id == current] as [String: Any] }
    let data = try! JSONSerialization.data(withJSONObject: list)
    FileHandle.standardOutput.write(data)
    exit(0)
}
guard let outFlag = args.firstIndex(of: "--out"), outFlag + 1 < args.count else {
    FileHandle.standardError.write("usage: oatcake-recorder --out <dir> --ask <socket> | --list-inputs\n".data(using: .utf8)!)
    exit(2)
}
let outDir = args[outFlag + 1]
let statusPath = "\(outDir)/\(RecorderFile.status)"

/// Whether the recording's folder is still there. Oatcake makes it; if it has gone (the recording
/// was cancelled or discarded) there's nothing to record into, and it isn't made again.
func folderExists() -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: outDir, isDirectory: &isDirectory) && isDirectory.boolValue
}
guard folderExists() else { exit(2) }

/// Whether another recorder is already at work in this folder. Then the folder is that recording's,
/// and this one leaves without touching anything in it.
func anotherRecorderIsHere() -> Bool {
    guard let text = try? String(contentsOfFile: "\(outDir)/\(RecorderFile.pid)", encoding: .utf8),
          let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1, pid != getpid() else { return false }
    // By its program, as Oatcake checks: a process ID left in the file can belong to something else by now.
    return isRunning(pid, program: ProgramName.recorder)
}
guard !anotherRecorderIsHere() else { exit(1) }
// A recording that's already over (stopped before this recorder got going) isn't started again.
guard !FileManager.default.fileExists(atPath: "\(outDir)/\(RecorderFile.meta)") else { exit(0) }

func fail(_ message: String) -> Never {
    if folderExists() { writeJSON(RecorderStatus(state: .error, error: message), to: statusPath) }
    try? FileManager.default.removeItem(atPath: "\(outDir)/\(RecorderFile.pid)")
    exit(1)
}

// Nothing is captured, and no permission is asked for, until it's known that Oatcake wants this.
switch RecorderGate.caller(forRecorder: ownRequirement() ?? "") {
case .anyone:
    break
case .nobody:
    fail("The recorder couldn’t check that Oatcake started it, so nothing was recorded. Install Oatcake again.")
case .mustMeet(let requirement):
    let askFlag = args.firstIndex(of: RecorderGate.argument)
    guard let askFlag, askFlag + 1 < args.count, oatcakeWants(outDir, askingAt: args[askFlag + 1], requirement: requirement) else {
        fail("The recorder only records when Oatcake asks it to, and it couldn’t confirm that Oatcake did.")
    }
}
try? "\(getpid())".write(toFile: "\(outDir)/\(RecorderFile.pid)", atomically: true, encoding: .utf8)

/// Only for a recording that never gets any audio: the times of one that does start with its first (RecordingStart).
let launchedAt = Date()
/// How long the Mac had slept before the recording: a sleep from now on pauses it (TrackFeed.drain,
/// pauseIfSlept), the writer and the main queue each counting from here.
let asleepAtStart = SleepClock.asleep
let micTrack: Track
let systemTrack: Track
do {
    micTrack = try Track(path: "\(outDir)/\(RecorderFile.micTrack)", asleep: asleepAtStart)
    systemTrack = try Track(path: "\(outDir)/\(RecorderFile.systemTrack)", asleep: asleepAtStart)
} catch {
    fail("cannot create audio files in \(outDir): \(error)")
}

guard requestMicAccess() else {
    fail("Microphone access is off. Turn on Oatcake in System Settings › Privacy & Security › Microphone.")
}

// The files Oatcake writes are looked at often and read only when they've changed (WatchedFile).
// The main queue is the only one that touches them.

/// The app writes {"uid": "<device UID>"} to mic.json to choose an input (null = the Mac's).
var micFile = WatchedFile(path: "\(outDir)/\(RecorderFile.mic)") { try? JSONDecoder().decode(MicRequest.self, from: $0) }
@MainActor func wantedMic() -> String? { micFile.read()?.uid }

/// The app writes {"paused": true} to pause.json to pause the recording, and false to carry on.
/// nil when there's no saying (no file yet, or one that can't be read): the recording stays as it is.
var pauseFile = WatchedFile(path: "\(outDir)/\(RecorderFile.pause)") { try? JSONDecoder().decode(PauseRequest.self, from: $0) }
@MainActor func wantsPause() -> Bool? { pauseFile.read()?.paused }

var ownerFile = WatchedFile(path: "\(outDir)/\(RecorderFile.owner)") { data -> pid_t? in
    pid_t(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0 > 1 ? $0 : nil }
}

/// Whether the Oatcake that owns this recording is still running. True when there's no saying.
@MainActor func ownerIsRunning() -> Bool {
    guard let pid = ownerFile.read() else { return true }
    // A process ID given out again to another program isn't Oatcake still running.
    return isRunning(pid, program: ProgramName.app)
}

/// Bytes free on the recording's disk.
/// Counts the purgeable space (snapshots, caches, iCloud files kept online) that macOS frees for a
/// write you asked for, so a disk that only looks full doesn't stop the call.
func freeSpace() -> Int64? {
    (try? URL(fileURLWithPath: outDir).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
}

/// The last answer freeSpace gave, and when it was asked (RecorderWatch.spaceLookDue says how often).
var lastFree: Int64?
var spaceAskedAt: Date?
@MainActor func freeSpaceByNow() -> Int64? {
    let now = Date()
    if RecorderWatch.spaceLookDue(lastAsked: spaceAskedAt, lastFree: lastFree, now: now) {
        lastFree = freeSpace()
        spaceAskedAt = now
    }
    return lastFree
}

/// The writer: every 50 ms, on a queue of its own, it takes what the captures have handed over,
/// converts it and writes it (TrackFeed), as fast or as slowly as the disk lets it. Pausing, resuming
/// and finishing run on it too, after taking what's there, so they fall between the right buffers.
let writerQueue = DispatchQueue(label: "oatcake-recorder.writer", qos: .userInitiated)

/// On the writer queue: takes what had arrived in each track by `now`, and has the main queue look at a
/// capture's format when its buffers suggest it changed. Both tracks are drained at the same moment, so
/// a sleep pauses both from the same moment too (TrackFeed.drain).
@Sendable func drain(_ tracks: [Track], at now: HostMoment = .now) {
    for track in tracks where track.drain(at: now) {
        DispatchQueue.main.async { MainActor.assumeIsolated { formatInDoubt(track) } }
    }
}

let drainTimer = DispatchSource.makeTimerSource(queue: writerQueue)
drainTimer.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(50), leeway: .milliseconds(10))
// @Sendable: a closure written at the top level here is otherwise the main actor's, and Swift stops
// the recorder the first time one runs on another queue.
drainTimer.setEventHandler { @Sendable [micTrack, systemTrack] in drain([micTrack, systemTrack]) }
drainTimer.resume()

let system = SystemAudioCapture(track: systemTrack)
let mic = MicCapture(track: micTrack)

@MainActor func formatInDoubt(_ track: Track) {
    if track === micTrack { mic.formatMayHaveChanged() } else { system.formatMayHaveChanged() }
}

do {
    try system.start()
} catch {
    fail("\(error)")
}
mic.wanted = wantedMic()
mic.check()

/// The recording's clock: the tracks', which are paused and resumed at the same moments, by setPaused
/// and, for a sleep, by the writer (TrackFeed.drain). There's no other: whether the recording is paused,
/// and how long it has recorded, are what the tracks say.
var clock: RecordingClock { micTrack.writer.clock }
let iso = ISO8601DateFormatter()

/**
 * A sleep pauses the recording, as if Pause had been pressed the moment the Mac went to sleep. The
 * writer pauses both tracks the first time it looks after waking, before it takes anything heard
 * since (TrackFeed.drain); the main queue looks for itself too, before every status and every look at
 * pause.json, and has the writer look at once if it hasn't yet, so that the pause is in place before
 * it's asked for and no status counts the sleep. It then asks for the pause in pause.json, as Oatcake
 * does (the next look at pause.json would undo it otherwise), so that the recording stays paused
 * until Oatcake asks for it to carry on (Resume), which carries on from it as from any other pause.
 * Asleep while already paused, it stays paused: the pause is all there is, and a Resume asked for in
 * the moment before the sleep and not yet followed is outdone by it. Says whether the Mac had slept.
 */
var sleeps = SleepWatch(asleep: asleepAtStart)
/// The recording is paused because the Mac slept, and nobody had asked for a pause: said in every
/// status until it's resumed, so that Oatcake can say so when the Mac wakes.
var pausedBySleep = false
/// macOS has said the Mac is about to sleep, and the tracks are being paused for it (powerWatch).
let sleepNotice = SleepNotice()
@MainActor @discardableResult func pauseIfSlept() -> Bool {
    let noticed = sleepNotice.pending
    let slept = sleeps.look(asleep: SleepClock.asleep) != nil
    guard noticed || slept else { return false }
    // After the notice's own pause if that's still on its way (it's on this queue too), and pausing
    // here as well in case it is: paused twice at the same place is paused once.
    writerQueue.sync {
        let now = HostMoment.now
        drain([micTrack, systemTrack], at: now)
        if noticed { for track in [micTrack, systemTrack] { track.writer.pause(at: now.date) } }
    }
    if clock.isPaused, wantsPause() != true {
        writeJSON(PauseRequest(paused: true), to: pauseFile.path)
        pausedBySleep = true
    }
    if noticed { sleepNotice.settle() }
    return true
}

/// macOS says so before the Mac sleeps, and the recording is paused then, on a queue of the notice's
/// own: the main queue can be held up for seconds as the audio devices close for the sleep. The
/// notice is noted first, so that the main queue, which asks for the pause in pause.json and says it
/// in the status (pauseIfSlept), doesn't resume a recording it finds paused before it has.
let powerQueue = DispatchQueue(label: "oatcake-recorder.power", qos: .userInitiated)
// @Sendable, as for the writer's timer: it runs on another queue.
let powerWatch = PowerWatch(queue: powerQueue) { @Sendable [micTrack, systemTrack, sleepNotice, writerQueue] in
    sleepNotice.note()
    writerQueue.sync {
        let now = HostMoment.now
        drain([micTrack, systemTrack], at: now)
        for track in [micTrack, systemTrack] { track.writer.pause(at: now.date) }
    }
}

/// Pauses the recording or carries on with it. The captures stay open either way, so the tracks
/// can't lose their place to a device that's slow to start again: while paused, the tracks throw
/// away what arrives. Both are told the same moment, so the same stretch is missing from each. On
/// the writer queue, once it has written what arrived before that moment: that's from before the
/// pause (or, resuming, from during it). The moment is when the writer looked for a sleep, so one it
/// finds is counted before the change (a sleep while paused is that pause), and any after it, after.
@MainActor func setPaused(_ paused: Bool) {
    if !paused { pausedBySleep = false }
    writerQueue.sync {
        let now = HostMoment.now
        drain([micTrack, systemTrack], at: now)
        for track in [micTrack, systemTrack] {
            if paused { track.writer.pause(at: now.date) } else { track.writer.resume(at: now.date) }
        }
    }
}

/// Where a track was paused, if it ever was.
@MainActor func pauses(_ track: Track) -> [Double]? {
    let pauses = track.writer.pauses
    return pauses.isEmpty ? nil : pauses
}

/// How much of a track the Mac skipped, if any.
@MainActor func skipped(_ track: Track) -> Double? {
    let skipped = track.writer.skipped
    return skipped > 0 ? skipped : nil
}

/// How much of a track there was no room for, if any.
@MainActor func dropped(_ track: Track) -> Double? {
    let dropped = track.feed.dropped
    return dropped > 0 ? dropped : nil
}

/// The offsets and pauses go in every status too, so a recorder that's killed or crashes still leaves them.
@MainActor func writeStatus() {
    pauseIfSlept()
    let start = RecordingStart(mic: micTrack.writer, system: systemTrack.writer)
    let clock = micTrack.writer.clock
    writeJSON(RecorderStatus(state: .recording, elapsed: start.elapsed(by: clock, at: HostMoment.now.date),
                             micLevel: Double(micTrack.writer.takePeak()), systemLevel: Double(systemTrack.writer.takePeak()),
                             micDevice: mic.device.map { MicChoice(uid: $0.uid, name: $0.name) },
                             micOffset: start.micOffset, systemOffset: start.systemOffset, startedAt: start.startedAt.map { iso.string(from: $0) },
                             paused: clock.isPaused ? true : nil, micPauses: pauses(micTrack), systemPauses: pauses(systemTrack),
                             micSkipped: skipped(micTrack), systemSkipped: skipped(systemTrack),
                             micDropped: dropped(micTrack), systemDropped: dropped(systemTrack),
                             pausedBySleep: clock.isPaused && pausedBySleep ? true : nil), to: statusPath)
}

var watch = RecorderWatch()
let statusTimer = DispatchSource.makeTimerSource(queue: .main)
statusTimer.schedule(deadline: .now() + 1, repeating: 1)
// The timer and the signals below are all handled on the main queue, which is where this program's state lives.
statusTimer.setEventHandler { MainActor.assumeIsolated {
    // Before the captures are looked at, which can be slow just after waking.
    pauseIfSlept()
    // Oatcake quitting stops the recorder itself; the ten minutes are for an Oatcake that crashed and wasn't opened again.
    let seen = RecorderSurroundings(folderExists: folderExists(), writeFailure: micTrack.writer.failure ?? systemTrack.writer.failure,
                                    ownerIsRunning: ownerIsRunning(), freeSpace: freeSpaceByNow())
    switch watch.look(at: seen, now: HostMoment.now.date) {
    case .carryOn:
        break
    case .abandon:
        // The recording was cancelled or discarded: there's nothing left to record into.
        mic.stop()
        system.stop()
        exit(0)
    case .finish(.cantWrite(let failure)):
        finish(because: "Recording stopped because the audio couldn’t be written to disk any more (\(failure)). What was recorded up to then is kept.")
    case .finish(.diskAlmostFull):
        finish(because: "Recording stopped because the disk is almost full. What was recorded up to then is kept.")
    case .finish(.oatcakeGone):
        finish(because: "Oatcake wasn’t running, so recording stopped by itself after ten minutes.")
    }
    // Paused or not: a capture that's kept going through a pause is there the moment it's over.
    mic.wanted = wantedMic()
    mic.check()
    system.check()
    writeStatus()
} }
statusTimer.resume()

// Pause and Resume are looked for oftener than anything else, and said straight away in a status
// of their own, so Oatcake's window can say "Paused" only once it's true; so is a sleep, which pauses
// the recording too, looked for first. Everything that stops a recording by itself (above) goes on
// while it's paused: a recorder that never hears Resume still finishes when Oatcake has been gone ten
// minutes.
let pauseTimer = DispatchSource.makeTimerSource(queue: .main)
pauseTimer.schedule(deadline: .now() + recorderPauseLook, repeating: recorderPauseLook)
pauseTimer.setEventHandler { MainActor.assumeIsolated {
    let slept = pauseIfSlept()
    // Not a resume while a sleep's notice is still to be dealt with: the tracks are paused for it
    // and pause.json doesn't say so yet. The next look deals with it.
    if let wanted = wantsPause(), wanted != clock.isPaused, wanted || !sleepNotice.pending {
        setPaused(wanted)
    } else if !slept {
        return
    }
    writeStatus()
} }
pauseTimer.resume()

/// Finishes the recording: meta.json, then a last status. `because` is why it stopped when it
/// wasn't asked to; Oatcake shows it. meta.json is written before the devices are stopped, which
/// can hang: Oatcake stops a recorder that's still there five seconds after it was asked to finish,
/// and the offsets would go with it.
@MainActor func finish(because reason: String? = nil) -> Never {
    statusTimer.cancel()
    pauseTimer.cancel()
    // The recording ends now: the captures hand over nothing more, and what they handed over before
    // is written before the tracks are closed.
    micTrack.feed.close()
    systemTrack.feed.close()
    drainTimer.cancel()
    writerQueue.sync {
        drain([micTrack, systemTrack])
        micTrack.writer.close()
        systemTrack.writer.close()
    }
    let start = RecordingStart(mic: micTrack.writer, system: systemTrack.writer)
    writeJSON(RecorderMeta(startedAt: iso.string(from: start.startedAt ?? launchedAt), endedAt: iso.string(from: Date()),
                           micOffset: start.micOffset ?? 0, systemOffset: start.systemOffset ?? 0,
                           micPauses: pauses(micTrack), systemPauses: pauses(systemTrack),
                           micSkipped: skipped(micTrack), systemSkipped: skipped(systemTrack),
                           micDropped: dropped(micTrack), systemDropped: dropped(systemTrack)),
              to: "\(outDir)/\(RecorderFile.meta)")
    mic.stop()
    system.stop()
    writeJSON(reason.map { RecorderStatus(state: .error, error: $0) } ?? RecorderStatus(state: .stopped), to: statusPath)
    try? FileManager.default.removeItem(atPath: "\(outDir)/\(RecorderFile.pid)")
    exit(reason == nil ? 0 : 1)
}

var signalSources: [DispatchSourceSignal] = []
for sig in [SIGINT, SIGTERM] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    // The closure's type is spelled out: finish() never returns, and the compiler in Xcode 26 can't
    // work out what a closure made only of that call should return.
    source.setEventHandler { MainActor.assumeIsolated { () -> Void in finish() } }
    source.resume()
    signalSources.append(source)
}

// A run loop on the main thread, rather than dispatchMain(): everything above that's handled on the
// main queue then really is on the main thread, which is what it says it is.
while true { RunLoop.main.run(mode: .default, before: .distantFuture) }
