import AppKit

@main struct Diagnostic {
    static func main() {
        let probe = Probe()
        let pending = PendingSample()
        func sample(afterEvent: Bool = false) {
            let reading = probe.read()
            print(Date(), "script", reading)
            if afterEvent && needsFollowUp(Playback(reading)) {
                pending.timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { _ in
                    MainActor.assumeIsolated { sample() }
                }
            }
        }
        guard CommandLine.arguments.contains("--events") else {
            sample()
            return
        }

        // Coalesce bursts of partial notifications before asking Music once.
        let center = DistributedNotificationCenter.default()
        let observer = center.addObserver(forName: .init("com.apple.Music.playerInfo"), object: nil, queue: .main) { note in
            let info = note.userInfo ?? [:]
            print(Date(), "event", ["Player State", "Name", "Artist"].map { info[$0] as? String ?? "-" })
            pending.timer?.invalidate()
            pending.timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { _ in MainActor.assumeIsolated { sample(afterEvent: true) } }
        }
        defer {
            center.removeObserver(observer)
            pending.timer?.invalidate()
        }
        sample()
        RunLoop.current.run(until: Date().addingTimeInterval(300))
    }

    private final class PendingSample {
        var timer: Timer?
    }
}
