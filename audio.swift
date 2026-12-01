import Foundation
import CoreAudio
import AudioToolbox

/// Bass cut for the Studio Display speakers, without eqMac:
/// a Core Audio process tap grabs everything that plays to the speakers (and mutes the original),
/// a low-shelf filter cuts the bass, and the result is played to the same speakers through a
/// private aggregate device. Runs only while the speakers are the default output.
final class BassCut {
    static let shared = BassCut()
    var onChange: (() -> Void)?
    enum State { case off, running, waiting, failed }
    private(set) var state = State.off

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "eqEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "eqEnabled"); refresh() }
    }
    var gainDB: Double {
        get { UserDefaults.standard.object(forKey: "bassGainDB") as? Double ?? -17 }
        set { UserDefaults.standard.set(newValue, forKey: "bassGainDB"); dsp.set(gainDB: newValue, freq: freq, rate: sampleRate) }
    }
    let freq = 250.0   // shelf corner, Hz (eqMac "Basic" bass band area)

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var activeDevice = AudioObjectID(kAudioObjectUnknown)
    private var sampleRate = 48000.0
    private let dsp = ShelfDSP()
    private let ioQueue = DispatchQueue(label: "bass-cut-io", qos: .userInteractive)
    private var pending: DispatchWorkItem?
    private var peakTimer: Timer?

    func start() {
        let sys = AudioObjectID(kAudioObjectSystemObject)
        for sel in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(sys, &addr, .main) { _, _ in
                self.scheduleRefresh()
                if sel == kAudioHardwarePropertyDevices { DisplayManager.shared.scheduleEvaluate(delay: 0.5) }
            }
        }
        refresh()
    }

    /// Studio Display's USB speakers exist ⇔ the monitor is powered and connected.
    func studioSpeakersPresent() -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == noErr else { return false }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &ids) == noErr else { return false }
        return ids.contains { isStudioSpeakers($0) }
    }

    func scheduleRefresh() {
        pending?.cancel()
        let w = DispatchWorkItem { self.refresh() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    /// Tear down or (re)build the chain to match the current default output.
    func refresh() {
        let dev = defaultOutput()
        let target: AudioObjectID? = (enabled && isStudioSpeakers(dev)) ? dev : nil
        if target == activeDevice && (target == nil || procID != nil) { updateStatus(); return }
        stop()
        if let target { build(on: target) }
        updateStatus()
    }

    private func updateStatus() {
        if !enabled { state = .off }
        else if procID != nil { state = .running }
        else if !isStudioSpeakers(defaultOutput()) { state = .waiting }
        else { state = .failed }
        onChange?()
    }

    private func build(on dev: AudioObjectID) {
        guard let uid: String = stringProp(dev, kAudioDevicePropertyDeviceUID) else { return }
        var me = AudioObjectID(kAudioObjectUnknown)
        var pid = getpid()
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &me)

        let desc = CATapDescription(excludingProcesses: me == kAudioObjectUnknown ? [] : [me], deviceUID: uid, stream: 0)
        desc.uuid = UUID()
        desc.name = "Studio Display Helper EQ"
        desc.isPrivate = true
        desc.isMixdown = false
        desc.muteBehavior = .mutedWhenTapped   // original sound comes back by itself if we stop
        var err = AudioHardwareCreateProcessTap(desc, &tapID)
        guard err == noErr else { hlog("tap create failed \(err) (no System Audio Recording permission?)"); return }

        let aggUID = "local.studio-display-helper.agg.\(UUID().uuidString)"
        let dict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Studio Display Helper EQ",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceMainSubDeviceKey: uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        err = AudioHardwareCreateAggregateDevice(dict as CFDictionary, &aggID)
        guard err == noErr else { hlog("aggregate create failed \(err)"); stop(); return }

        sampleRate = doubleProp(aggID, kAudioDevicePropertyNominalSampleRate) ?? 48000
        dsp.reset()
        dsp.set(gainDB: gainDB, freq: freq, rate: sampleRate)
        let dsp = self.dsp
        err = AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, ioQueue) { _, inData, _, outData, _ in
            dsp.process(input: inData, output: outData)
        }
        guard err == noErr else { hlog("ioproc failed \(err)"); stop(); return }
        err = AudioDeviceStart(aggID, procID)
        guard err == noErr else { hlog("start failed \(err)"); stop(); return }
        activeDevice = dev
        peakTimer?.invalidate()
        peakTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
            if dsp.peak > 0.001 { hlog(String(format: "eq input peak %.3f", dsp.peak)); dsp.peak = 0 }
        }
        hlog("bass cut ON for \(uid) @ \(sampleRate) Hz, \(gainDB) dB")
    }

    func stop() {
        if let procID, aggID != kAudioObjectUnknown {
            AudioDeviceStop(aggID, procID)
            AudioDeviceDestroyIOProcID(aggID, procID)
            hlog("bass cut OFF")
        }
        procID = nil
        if aggID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggID); aggID = AudioObjectID(kAudioObjectUnknown) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID); tapID = AudioObjectID(kAudioObjectUnknown) }
        activeDevice = AudioObjectID(kAudioObjectUnknown)
    }

    // MARK: Core Audio helpers

    func defaultOutput() -> AudioObjectID {
        var dev = AudioObjectID(kAudioObjectUnknown)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev)
        return dev
    }

    func isStudioSpeakers(_ dev: AudioObjectID) -> Bool {
        guard dev != kAudioObjectUnknown, let name: String = stringProp(dev, kAudioObjectPropertyName) else { return false }
        return name.localizedCaseInsensitiveContains("Studio Display")
    }

    private func stringProp(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }

    private func doubleProp(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> Double? {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var v: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }
}

/// RBJ low-shelf biquad, per channel. Float32 buffers, interleaved or not.
final class ShelfDSP: @unchecked Sendable {
    var peak: Float = 0   // input peak since last read (diagnostics)
    private var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    private var x1 = [Float](repeating: 0, count: 32), x2 = [Float](repeating: 0, count: 32)
    private var y1 = [Float](repeating: 0, count: 32), y2 = [Float](repeating: 0, count: 32)

    func reset() {
        for i in 0..<32 { x1[i] = 0; x2[i] = 0; y1[i] = 0; y2[i] = 0 }
    }

    func set(gainDB: Double, freq: Double, rate: Double) {
        let A = pow(10, gainDB / 40), w = 2 * Double.pi * freq / rate
        let cw = cos(w), alpha = sin(w) / 2 * sqrt(2.0)   // shelf slope S = 1
        let sA = 2 * sqrt(A) * alpha
        let a0 = (A + 1) + (A - 1) * cw + sA
        b0 = Float(A * ((A + 1) - (A - 1) * cw + sA) / a0)
        b1 = Float(2 * A * ((A - 1) - (A + 1) * cw) / a0)
        b2 = Float(A * ((A + 1) - (A - 1) * cw - sA) / a0)
        a1 = Float(-2 * ((A - 1) + (A + 1) * cw) / a0)
        a2 = Float(((A + 1) + (A - 1) * cw - sA) / a0)
    }

    func process(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outs = UnsafeMutableAudioBufferListPointer(output)
        var inTotal = 0
        for b in ins { inTotal += Int(b.mNumberChannels) }
        var outCh = 0
        for ob in outs {
            guard let od = ob.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = Int(ob.mNumberChannels)
            let frames = Int(ob.mDataByteSize) / 4 / max(n, 1)
            for c in 0..<n {
                let g = outCh + c
                var src: UnsafeMutablePointer<Float>? = nil, stride = 1, inFrames = 0
                if inTotal > 0 {
                    var idx = g % inTotal
                    for ib in ins {
                        let m = Int(ib.mNumberChannels)
                        if idx < m, let d = ib.mData?.assumingMemoryBound(to: Float.self) {
                            src = d + idx; stride = m; inFrames = Int(ib.mDataByteSize) / 4 / max(m, 1); break
                        }
                        idx -= m
                    }
                }
                let s = min(g, 31)
                var px1 = x1[s], px2 = x2[s], py1 = y1[s], py2 = y2[s]
                for f in 0..<frames {
                    let x: Float = (src != nil && f < inFrames) ? src![f * stride] : 0
                    if abs(x) > peak { peak = abs(x) }
                    let y = b0 * x + b1 * px1 + b2 * px2 - a1 * py1 - a2 * py2
                    px2 = px1; px1 = x; py2 = py1; py1 = y
                    od[f * n + c] = y
                }
                x1[s] = px1; x2[s] = px2; y1[s] = py1; y2[s] = py2
            }
            outCh += n
        }
    }
}
