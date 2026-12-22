import AVFoundation

final class SoundEngine: @unchecked Sendable {
    var enabled = true
    var rpm: Float = 0
    var throttle: Float = 0
    var screech: Float = 0
    var rain: Float = 0
    var boost: Float = 0

    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var phaseMain: Float = 0
    private var phaseSub: Float = 0
    private var phaseScreech: Float = 0
    private var noiseState: UInt32 = 0x9E3779B9
    private var rainNoise: Float = 0
    private var screechNoise: Float = 0
    private var crashImpulse: Float = 0
    private let sampleRate: Float = 44100

    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 2) else { return }
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self else { return noErr }
            self.render(frameCount: frameCount, audioBufferList: audioBufferList)
            return noErr
        }
        source = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.8
        do {
            try engine.start()
        } catch {
            // Sound is optional; the game runs silently if audio is unavailable.
        }
    }

    func crash() {
        crashImpulse = 1
    }

    func setIdle() {
        rpm = 0
        throttle = 0
        screech = 0
        rain = 0
        boost = 0
    }

    private func render(frameCount: AVAudioFrameCount, audioBufferList: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
        guard buffers.count > 0, let left = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return }
        let right: UnsafeMutablePointer<Float>? = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil

        let frames = Int(frameCount)
        let on = enabled
        let rpmV = on ? rpm : 0
        let thrV = on ? throttle : 0
        let scrV = on ? screech : 0
        let rainV = on ? rain : 0
        let boostV = on ? boost : 0
        var crashV = on ? crashImpulse : 0

        let twoPi = Float.pi * 2
        let baseFreq = 42 + rpmV * 150 + boostV * 55
        let mainInc = twoPi * baseFreq / sampleRate
        let subInc = twoPi * baseFreq * 0.5 / sampleRate
        let screechInc = twoPi * (820 + rpmV * 480 + boostV * 140) / sampleRate

        var noise = noiseState
        var rainF = rainNoise
        var screechF = screechNoise

        for i in 0..<frames {
            noise = noise &* 1664525 &+ 1013904223
            let white = Float((noise >> 8) & 0xFFFF) / 32768.0 - 1.0

            phaseMain += mainInc
            if phaseMain > twoPi { phaseMain -= twoPi }
            phaseSub += subInc
            if phaseSub > twoPi { phaseSub -= twoPi }

            let engineTone = sin(phaseMain) * 0.55 + sin(phaseMain * 2) * 0.22 + sin(phaseSub) * 0.35
            let engineAmp = 0.035 + thrV * 0.15 + rpmV * 0.10 + boostV * 0.05
            var mix = engineTone * engineAmp

            if boostV > 0.01 {
                mix += white * 0.03 * boostV
            }

            rainF += (white - rainF) * 0.30
            mix += rainF * 0.11 * rainV

            if scrV > 0.01 {
                phaseScreech += screechInc
                if phaseScreech > twoPi { phaseScreech -= twoPi }
                screechF += (white - screechF) * 0.55
                let tone = sin(phaseScreech) * 0.55 + sin(phaseScreech * 1.5) * 0.2
                mix += (tone * 0.5 + (screechF - rainF) * 0.8) * scrV * 0.10
            }

            if crashV > 0.001 {
                mix += white * crashV * 0.35
            }

            let sample = max(-0.9, min(0.9, mix))
            left[i] = sample
            if let right { right[i] = sample }
        }

        noiseState = noise
        rainNoise = rainF
        screechNoise = screechF
        crashImpulse = max(0, crashImpulse - Float(frames) / sampleRate * 1.8)
    }
}
