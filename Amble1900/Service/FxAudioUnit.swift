import AudioToolbox
import AVFoundation

/// 接在 AVAudioEngine 混音器和输出之间的自定义音效节点（进程内 AUv3），
/// 每块声音交给 C++ 的 Dsp（Native/dsp.h）处理，并把结果写进频谱取样环。
final class FxAudioUnit: AUAudioUnit {
    static let desc = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: fourCC("ambx"),
        componentManufacturer: fourCC("Ambl"),
        componentFlags: 0,
        componentFlagsMask: 0)

    private static var registered = false

    static func register() {
        if registered { return }
        AUAudioUnit.registerSubclass(FxAudioUnit.self, as: desc, name: "Ambl: amble1900 FX", version: 1)
        registered = true
    }

    /// C++ 音效对象（FxBridge.h），生命周期和这个节点一样
    let handle: UnsafeMutableRawPointer
    private var inBus: AUAudioUnitBus!
    private var outBus: AUAudioUnitBus!
    private var inArr: AUAudioUnitBusArray!
    private var outArr: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        handle = amb_fx_create(44100)
        try super.init(componentDescription: componentDescription, options: options)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        inBus = try AUAudioUnitBus(format: fmt)
        outBus = try AUAudioUnitBus(format: fmt)
        inArr = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inBus])
        outArr = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outBus])
        maximumFramesToRender = 4096
    }

    deinit {
        amb_fx_destroy(handle)
    }

    override var inputBusses: AUAudioUnitBusArray { inArr }
    override var outputBusses: AUAudioUnitBusArray { outArr }
    override var canProcessInPlace: Bool { true }

    var sampleRate: Double { outBus.format.sampleRate }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        amb_fx_reset(handle, outBus.format.sampleRate)
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let h = handle
        return { flags, timestamp, frameCount, _, outputData, _, pullInputBlock in
            guard let pull = pullInputBlock else { return kAudioUnitErr_NoConnection }
            let err = pull(flags, timestamp, frameCount, 0, outputData)
            if err != noErr { return err }
            let abl = UnsafeMutableAudioBufferListPointer(outputData)
            guard abl.count > 0, let l = abl[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let r = abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Float.self) : nil
            amb_fx_process(h, l, r, Int32(frameCount))
            return noErr
        }
    }
}

private func fourCC(_ s: String) -> FourCharCode {
    var v: FourCharCode = 0
    for u in s.utf8.prefix(4) {
        v = (v << 8) | FourCharCode(u)
    }
    return v
}
