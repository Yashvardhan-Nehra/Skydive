import AudioToolbox
import AVFoundation
import Speech

/// The Mac's microphone. It records straight into the recogniser's format in pieces of 20 ms,
/// so hardly any sound is lost when the person lets go of the key.
final class Microphone: AudioSource {
    private var queue: AudioQueueRef?
    private var sound: AsyncStream<AnalyzerInput>.Continuation?

    func start(_ format: AVAudioFormat, loudness: @escaping @Sendable (Double) -> Void) throws -> AsyncStream<AnalyzerInput> {
        // Checked first, because recording without permission would make macOS ask for it.
        guard SpeechSetup.microphone == .allowed else { throw SpeechError.microphoneNotAllowed }
        guard AVCaptureDevice.default(for: .audio) != nil else { throw SpeechError.noMicrophone }

        let (stream, sound) = AsyncStream<AnalyzerInput>.makeStream()
        self.sound = sound
        let bytesPerFrame = format.streamDescription.pointee.mBytesPerFrame
        var status = AudioQueueNewInputWithDispatchQueue(
            &queue, format.streamDescription, 0, DispatchQueue(label: "Microphone", qos: .userInteractive)
        ) { queue, buffer, _, _, _ in
            let size = buffer.pointee.mAudioDataByteSize
            if size > 0, let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size / bytesPerFrame) {
                copy.frameLength = copy.frameCapacity
                copy.mutableAudioBufferList.pointee.mBuffers.mData?.copyMemory(from: buffer.pointee.mAudioData, byteCount: Int(size))
                loudness(copy.loudness)
                sound.yield(AnalyzerInput(buffer: copy))
            }
            AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
        }
        guard status == noErr, let queue else { throw SpeechError.microphoneFailed(status) }

        let pieceSize = UInt32(format.sampleRate / 50) * bytesPerFrame
        for _ in 0..<16 {
            var buffer: AudioQueueBufferRef?
            AudioQueueAllocateBuffer(queue, pieceSize, &buffer)
            if let buffer { AudioQueueEnqueueBuffer(queue, buffer, 0, nil) }
        }
        status = AudioQueueStart(queue, nil)
        guard status == noErr else {
            stop()
            throw SpeechError.microphoneFailed(status)
        }
        return stream
    }

    func stop() {
        // The recogniser starts on the last words at once, while the microphone turns off.
        sound?.finish()
        if let queue { AudioQueueDispose(queue, true) }
        queue = nil
    }

    deinit { stop() }
}

extension AVAudioPCMBuffer {
    /// From 0 for a quiet room to 1 for a loud voice, in even steps to the ear.
    var loudness: Double {
        let count = Int(frameLength)
        guard count > 0 else { return 0 }
        var power = 0.0
        if let samples = int16ChannelData?[0] {
            for i in 0..<count { power += pow(Double(samples[i * stride]) / 32_768, 2) }
        } else if let samples = floatChannelData?[0] {
            for i in 0..<count { power += pow(Double(samples[i * stride]), 2) }
        }
        guard power > 0 else { return 0 }
        let decibels = 10 * log10(power / Double(count))
        return min(max((decibels + 50) / 38, 0), 1)
    }
}
