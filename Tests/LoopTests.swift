import Foundation

@MainActor enum LoopTests {
    static func run() async -> Int {
        var checks = 0
        func check(_ result: Bool, _ line: Int = #line) {
            precondition(result, "Loop test failed at \(line)")
            checks += 1
        }
        let sample = await MusicReader.read()
        check(sample.playback == .playing("Sample", "Artist"))
        check(Reading(["unavailable", "-1712"]).error == -1712)
        check(Reading(["playing", "", "", "-1728"]).error == -1728)
        check(Reading(["playing", "Song", "Artist", "24"]).error == nil)

        let child = Process()
        child.environment = ["SIMULATE_STALL": "yes"]
        let stalled = Task { await MusicReader.run(child) }
        for _ in 0..<100 where !child.isRunning {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        check(child.isRunning)
        stalled.cancel()
        let interrupted = await stalled.value
        check(!child.isRunning && interrupted.playback == .unknown)

        let a = Reading(["playing", "A", "Artist"])
        let b = Reading(["playing", "B", "Artist"])
        let unavailable = Reading(["unavailable"])
        var evidence = MusicEvidence()
        evidence.event(state: "Playing", title: "A", artist: "Artist")
        check(evidence.verify(a.playback) == a.playback)
        evidence.wake()
        check(evidence.verify(b.playback) == b.playback)
        evidence.event(state: "Playing", title: "B", artist: "Artist")
        evidence.wake()
        check(evidence.verify(a.playback) == .unknown)
        let pause = Reading(["paused"])
        let manual = Status(status_text: "Busy", status_emoji: ":calendar:", status_expiration: 0)
        var current = a
        var remote = Status.empty
        var reads = 0
        var writes: [Status] = []
        var second = 100
        var duringMusic: (() -> Void)?
        var duringGet: (() -> Void)?
        var duringSet: (() -> Void)?
        var failure: Failure?
        let loop = SyncLoop {
            duringMusic?()
            return current
        }
        loop.now = { second }
        loop.uptime = { Double(second) }
        loop.profile = { change in
            if let change {
                duringSet?()
                writes.append(change)
                remote = change
            } else {
                reads += 1
                duringGet?()
                if let failure { throw failure }
            }
            return remote
        }
        func fire() async { await loop.fire()?.value }
        func playing(_ name: String?) {
            loop.event(state: "Playing", title: name, artist: "Artist")
        }
        // Saved credentials alone cannot turn on profile traffic.
        await fire()
        check(reads == 0 && writes.isEmpty && loop.delay == nil)
        loop.enabled = true
        playing("B")
        playing(nil)
        check(loop.delay == 1.3)
        await fire()
        check(loop.playback == .unknown && reads == 0 && loop.delay == 4)
        loop.refresh()
        await fire()
        check(loop.playback == .unknown && reads == 0)
        current = b
        await fire()
        check(writes == [.song("B", "Artist", now: 100)] && loop.delay == 120)
        check(writes.first?.status_emoji == ":slackmusic:")
        // A partial skip must not renew a previously confirmed song.
        second = 220
        playing(nil)
        await fire()
        check(loop.playback == .unknown && writes.count == 1 && reads == 1)
        playing("B")
        await fire()
        check(writes.count == 2 && remote.status_expiration == 400)
        second = 230
        // Manual edit while verification is running must be observed.
        duringMusic = { remote = manual }
        await fire()
        check(loop.sync.suspended && writes.count == 2 && remote == manual)
        duringMusic = nil
        loop.sync.suspended = false
        remote = .empty

        // A response for a prior generation must never submit a stale write.
        duringGet = { playing("A") }
        await fire()
        check(writes.count == 2 && loop.delay == 1.3)
        duringGet = { second += 4 }
        current = a
        await fire()
        check(writes.count == 2 && loop.delay == 2)
        duringGet = nil
        second += 2
        failure = .retry(41)
        await fire()
        check(loop.delay == 41)
        failure = nil
        let priorReads = reads
        playing("B")
        current = b
        await fire()
        check(reads == priorReads && loop.delay == 41)
        second += 41
        // Simulate a pause while a successful write is being acknowledged.
        duringSet = {
            current = pause
            loop.event(state: "Paused", title: nil, artist: nil)
            check(loop.fire() == nil)
        }
        await fire()
        check(loop.sync.owned == remote && writes.count == 3 && loop.delay == 0.1)
        duringSet = nil
        await fire()
        check(loop.delay == 30)
        second += 29
        await fire()
        check(writes.count == 3 && loop.delay == 1)
        second += 1
        await fire()
        check(writes.last == .empty && loop.sync.owned == nil && loop.delay == nil)

        // A new Music process has no event history from the prior session.
        loop.evidence = MusicEvidence()
        current = unavailable
        loop.refresh()
        for delay in [4, 12, 30] {
            await fire()
            check(loop.delay == Double(delay))
            second += delay
        }
        current = b
        await fire()
        check(writes.count == 5 && loop.delay == 120)
        current = unavailable
        loop.refresh()
        for _ in 0..<4 { await fire() }
        check(loop.delay == nil && writes.count == 5)
        loop.event(state: "Paused", title: "B", artist: "Artist")
        current = b
        await fire()
        check(loop.playback == .unknown && writes.count == 5)
        loop.event(state: "Stopped", title: nil, artist: nil)
        await fire()
        check(loop.playback == .unknown && writes.count == 5)
        loop.asleep = true
        check(loop.fire() == nil)
        loop.asleep = false
        check(loop.delay == 2)
        current = a
        second += 10
        await fire()
        check(loop.playback == a.playback && writes.count == 6)
        loop.refresh()
        duringGet = { loop.cancel() }
        second += 120
        await fire()
        check(writes.count == 6 && loop.delay == nil)
        duringGet = nil
        var invalidated = false
        loop.invalidateAccount = { invalidated = true }
        failure = .rejected("token_revoked")
        await fire()
        check(!loop.enabled && invalidated && loop.message.contains("token_revoked"))
        loop.cancel()
        checks += await statusRecovery()
        return checks
    }

    private static func statusRecovery() async -> Int {
        var checks = 0
        func check(_ value: Bool, _ line: Int = #line) {
            precondition(value, "Status recovery failed at line \(line)")
            checks += 1
        }
        let song = Reading(["playing", "Song", "Artist"])
        let previous = Status.song("Song", "Artist", now: 100)
        let renewed = Status.song("Song", "Artist", now: 220)
        let response = HTTPURLResponse(url: URL(string: "https://slack.com")!, statusCode: 200,
                                       httpVersion: nil, headerFields: nil)!
        for expiration in [#", "status_expiration":280"#, ""] {
            var current = Reading(["paused"])
            var clock = 110
            var remote = previous
            var verified = true
            let loop = SyncLoop { current }
            loop.enabled = true
            loop.sync.owned = previous
            loop.now = { clock }
            loop.invalidateAccount = { verified = false }
            loop.profile = { change in
                guard let change else { return remote }
                remote = change
                if change.blank {
                    let json = #"{"ok":true,"profile":{"status_text":"","status_emoji":""\#(expiration)}}"#
                    return try Slack.parse(Data(json.utf8), response)
                }
                return change
            }
            await loop.fire()?.value
            clock += 30
            await loop.fire()?.value
            check(verified && loop.live && remote.blank && loop.sync.owned == nil)
            clock += 600
            current = song
            loop.event(state: "Playing", title: "Song", artist: "Artist")
            await loop.fire()?.value
            check(loop.live && remote == .song("Song", "Artist", now: clock))
            loop.cancel()
        }

        // A non-expiring manual emoji must latch the override even when
        // Slack omits expiration and the user clears it before the next read.
        let manual = SyncLoop { song }
        manual.enabled = true
        manual.sync.owned = previous
        var time = 220
        manual.now = { time }
        manual.profile = { change in
            check(change == nil)
            if time > previous.status_expiration { return .empty }
            let json = #"{"ok":true,"profile":{"status_text":"","status_emoji":":calendar:"}}"#
            return try Slack.parse(Data(json.utf8), response)
        }
        await manual.fire()?.value
        check(manual.sync.suspended && manual.enabled)
        time = 400
        await manual.fire()?.value
        check(!manual.live && manual.sync.suspended)
        manual.cancel()

        // Repeated unreadable profiles cannot trigger endless requests or a logout.
        let unreadable = SyncLoop { song }
        unreadable.enabled = true
        unreadable.profile = { change in
            check(change == nil)
            throw Failure.invalid
        }
        for expected: Double? in [2, 4, nil] {
            await unreadable.fire()?.value
            check(unreadable.live && unreadable.delay == expected)
        }
        unreadable.cancel()

        // The renewal took effect but Slack echoed the old profile. Only
        // reclaim the exact requested tuple on the next successful read.
        for manualEdit in [false, true] {
            var clock = 220
            var remote = previous
            var writes = 0
            var verified = true
            let loop = SyncLoop { song }
            loop.enabled = true
            loop.sync.owned = previous
            loop.now = { clock }
            loop.invalidateAccount = { verified = false }
            loop.profile = { change in
                guard let change else { return remote }
                writes += 1
                remote = change
                return previous
            }
            await loop.fire()?.value
            check(verified && loop.live && remote == renewed && loop.delay != nil)
            if manualEdit { remote = .song("Song", "Artist", now: 221) }
            clock += 7
            await loop.fire()?.value
            check(verified && writes == 1 && loop.sync.suspended == manualEdit)
            if !manualEdit { check(loop.sync.owned == renewed && loop.delay == 113) }
            loop.cancel()
        }
        return checks
    }
}
