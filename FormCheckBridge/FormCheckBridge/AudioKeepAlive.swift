import AVFoundation

/// Plays a silent audio session to keep the app alive in the background.
/// Uses .mixWithOthers so Spotify and other audio apps are unaffected.
final class AudioKeepAlive {
    private var player: AVAudioPlayer?

    func start() {
        do {
            try AVAudioSession.sharedInstance().setCategory(
                .playback,
                options: .mixWithOthers
            )
            try AVAudioSession.sharedInstance().setActive(true)

            // 1-second silent PCM buffer looped indefinitely
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            let frameCount = AVAudioFrameCount(44100)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
            buffer.frameLength = frameCount
            // Buffer is zero-initialised — silence by default

            // Write buffer to a temp file so AVAudioPlayer can loop it
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("formcheck_silence.caf")
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)

            player = try AVAudioPlayer(contentsOf: url)
            player?.numberOfLoops = -1  // loop forever
            player?.volume = 0
            player?.play()
        } catch {
            // Non-fatal: app may still run in foreground without keepalive
            print("[AudioKeepAlive] setup failed: \(error)")
        }
    }
}
