import Foundation

@main struct Tests {
    @MainActor static func main() async throws {
        if CommandLine.arguments.last == "--music-read" {
            // Simulate the child process without accessing Music or Keychain.
            if ProcessInfo.processInfo.environment["SIMULATE_STALL"] == "yes" { sleep(5) }
            print(#"["playing","Sample","Artist","12"]"#)
            return
        }
        var count = 0
        func check(_ value: Bool, _ line: Int = #line) {
            precondition(value, "Failed at line \(line)")
            count += 1
        }
        let first = Playback.playing("Song", "Artist")
        let next = Playback.playing("Final", "Artist")
        let idle = Playback.idle("paused")
        let status = Status.song("Song", "Artist", now: 100)
        let other = Status(status_text: "Lunch", status_emoji: ":sandwich:", status_expiration: 0)
        check(status.status_text == "Song — Artist" && status.status_emoji == ":slackmusic:")
        check(status.status_expiration == 280)
        var evidence = MusicEvidence()
        evidence.event(state: "Playing", title: "New", artist: "Artist")
        check(evidence.verify(Playback(["playing", "Old", "Artist"])) == .unknown)
        check(Playback(["playing", "", "Artist"]) == .unknown)
        check(Playback(["unavailable"]) == .unknown)
        check(Playback(["playing", "Song", "Artist"]) == first)
        check(needsFollowUp(.idle("stopped")))
        check(needsFollowUp(.unknown))
        check(!needsFollowUp(first) && !needsFollowUp(idle))
        let long = Status.song(String(repeating: "a", count: 99) + "🎸", "Band", now: 0)
        check(long.status_text.count == 99)
        check(Status.song(String(repeating: "界", count: 150), "Band", now: 0).status_text.count == 100)
        let standard = Status.song("Song", "Artist", now: 100, emoji: .standard)
        check(standard.status_emoji == ":musical_note:")
        var custom = Sync(owned: standard)
        let purple = Status.song("Song", "Artist", now: 110, emoji: .purple)
        check(purple.status_emoji == ":slackmusic:")
        check(custom.decide(first, remote: standard, now: 110) == .write(purple))
        custom.owned = purple
        check(custom.decide(first, remote: purple, now: 111) == .wait(230))
        custom.emoji = .standard
        check(custom.decide(first, remote: purple, now: 111) == .write(.song("Song", "Artist", now: 111, emoji: .standard)))
        check(custom.decide(first, remote: other, now: 111) == .suspend)
        var sync = Sync()
        check(sync.decide(first, remote: other, now: 100) == .suspend)
        check(sync.decide(first, remote: .empty, now: 110) == .suspend)
        sync.suspended = false
        check(sync.decide(first, remote: .empty, now: 100) == .write(status))
        sync.owned = status
        check(sync.decide(first, remote: status, now: 219) == .wait(220))
        check(sync.decide(first, remote: status, now: 220) == .write(.song("Song", "Artist", now: 220)))
        check(sync.decide(.unknown, remote: status, now: 225) == .idle)
        sync.observe(idle, now: 120)
        sync.observe(idle, now: 149)
        check(sync.decide(idle, remote: status, now: 149) == .wait(150))
        check(sync.decide(idle, remote: status, now: 150) == .write(.empty))
        var copy = sync
        check(copy.decide(idle, remote: other, now: 150) == .suspend)
        copy = sync
        check(copy.decide(first, remote: .empty, now: 279) == .suspend)
        copy = sync
        check(copy.decide(first, remote: .song("Song", "Artist", now: 101), now: 130) == .suspend)
        copy = sync
        check(copy.decide(first, remote: .empty, now: 280) == .write(.song("Song", "Artist", now: 280)))
        sync.observe(first, now: 151)
        check(sync.pausedAt == nil)
        sync.nextWrite = 158
        check(sync.decide(next, remote: status, now: 153) == .wait(158))
        check(sync.decide(next, remote: status, now: 158) == .write(.song("Final", "Artist", now: 158)))
        sync.failed(now: 158, retryAfter: nil)
        check(sync.retryAt == 160)
        sync.failed(now: 160, retryAfter: nil)
        check(sync.retryAt == 164)
        let url = URL(string: "https://slack.com")!
        func response(_ code: Int, _ headers: [String:String] = [:]) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: headers)!
        }
        do {
            _ = try Slack.parse(Data(), response(429, ["Retry-After":"34"]))
            fatalError()
        } catch Failure.retry(let delay) {
            check(delay == 34)
            sync.failed(now: 164, retryAfter: delay)
            check(sync.decide(next, remote: status, now: 197) == .wait(198))
        }
        do {
            _ = try Slack.parse(Data(), response(503))
            fatalError()
        } catch Failure.retry(let delay) { check(delay == nil) }
        let body = Data(#"{"ok":true,"profile":{"status_text":"","status_emoji":"","status_expiration":0}}"#.utf8)
        let blank = try Slack.parse(body, response(200))
        check(blank == .empty)
        for incomplete in [
            #"{"ok":true,"profile":{"status_text":""}}"#,
            #"{"ok":true}"#
        ] {
            do {
                _ = try Slack.parse(Data(incomplete.utf8), response(200))
                fatalError("Incomplete profile accepted")
            } catch Failure.invalid { check(!Failure.invalid.requiresVerification) }
        }
        do {
            _ = try Slack.parse(Data(), response(401))
            fatalError()
        } catch let error as Failure { check(error.requiresVerification) }
        check(!Failure.rejected("missing_scope").requiresVerification)
        do {
            _ = try Slack.parse(Data(#"{"ok":false,"error":"private data"}"#.utf8), response(200))
            fatalError()
        } catch Failure.rejected(let message) { check(message == "API error") }
        count += await LoopTests.run()
        print("Passed \(count) offline checks")
    }
}
