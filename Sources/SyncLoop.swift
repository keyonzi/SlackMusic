import Foundation

// All scheduling decisions stay on the main actor. Music and Slack suspend
// independently, so a new event can invalidate a pending read immediately.
@MainActor final class SyncLoop {
    var sync = Sync()
    var evidence = MusicEvidence()
    var enabled = false
    var asleep = false {
        didSet {
            if asleep { cancel() }
            else if oldValue { evidence.wake(); refresh(after: 2) }
        }
    }
    var invalidateAccount: () -> Void = {}
    var playback = Playback.unknown
    var message = "Preview • Slack disconnected"
    var live: Bool { enabled && !sync.suspended && !asleep && profile != nil }
    var profile: ((Status?) async throws -> Status)?
    var report: (String) -> Void = { _ in }
    var render: () -> Void = {}
    var now: () -> Int = { Int(Date().timeIntervalSince1970) }
    var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    let read: () async -> Reading
    private var timer: Timer?
    private var operation: Task<Void, Never>?
    private var version = 0
    private var pending = false
    private var attempts = 0
    private var invalidReplies = 0
    private(set) var delay: Double?

    init(read: @escaping () async -> Reading) { self.read = read }

    func event(state: String?, title: String?, artist: String?) {
        guard !asleep else { return }
        evidence.event(state: state, title: title, artist: artist)
        report("Music event")
        refresh(after: 1.3)
    }
    func refresh(after seconds: Double = 0) {
        attempts = 0
        invalidReplies = 0
        schedule(seconds)
    }
    func cancel() {
        timer?.invalidate()
        delay = nil
        version += 1
        pending = false
        operation?.cancel()
    }
    private func schedule(_ seconds: Double) {
        version += 1
        timer?.invalidate()
        pending = false
        guard !asleep else { return }
        let interval = max(0.1, seconds)
        delay = interval
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.fire() }
        }
    }
    // A burst has one deadline. If it fires during a write, reconcile the
    // acknowledgment first and sample just the latest selection afterwards.
    @discardableResult func fire() -> Task<Void, Never>? {
        timer?.invalidate()
        delay = nil
        guard !asleep else { return nil }
        guard operation == nil else { pending = true; return nil }
        let ticket = version
        operation = Task {
            defer {
                operation = nil
                if pending && !asleep { pending = false; schedule(0) }
                render()
            }
            guard !Task.isCancelled, ticket == version else { return }
            let reading = await read()
            guard ticket == version, !Task.isCancelled else { return }
            playback = evidence.verify(reading.playback)
            report("Music " + reading.state + (reading.error.map { " error \($0)" } ?? "")
                   + (playback == .unknown ? " • unverified" : ""))
            sync.observe(playback, now: now())
            render()
            if needsFollowUp(playback) || playback == .idle("closed") {
                if attempts == 0 || (playback == .unknown && attempts < 3) {
                    schedule([4, 12, 30][attempts])
                    attempts += 1
                    return
                }
                if playback == .unknown {
                    if live { message = "Unverified • refresh Music" }
                    return
                }
            }
            attempts = 0
            guard live, let profile else { return }
            if case .idle = playback {
                guard sync.owned != nil || sync.unconfirmed != nil, let deadline = sync.clearAt else { return }
                if deadline > now() { schedule(Double(deadline - now())); return }
            }
            if sync.allowedAt > now() { schedule(Double(sync.allowedAt - now())); return }
            await reconcile(profile, ticket: ticket)
        }
        return operation
    }

    private func reconcile(_ profile: (Status?) async throws -> Status, ticket: Int) async {
        var submitted: Status?
        do {
            // Music was verified before this read. No further Music calls
            // between the final ownership check and submission to Slack.
            let started = uptime()
            let remote = try await profile(nil)
            guard live, ticket == version, !Task.isCancelled else { return }
            guard uptime() - started < 3 else { throw Failure.retry(nil) }
            switch sync.decide(playback, remote: remote, now: now()) {
            case .suspend:
                message = "Status changed • clear it in Slack before resuming"
                report("Ownership mismatch")
            case .idle: message = "Connected • idle"
            case .wait(let time):
                message = "Connected • status current"
                schedule(Double(time - now()))
            case .write(let target):
                sync.nextWrite = now() + 7
                submitted = target
                let saved = try await profile(target)
                guard !Task.isCancelled else { return }
                guard saved == target else { throw Failure.invalid }
                sync.owned = saved.blank ? nil : saved
                message = saved.blank ? "Connected • cleared" : "Connected • status set"
                report(saved.blank ? "Clear OK" : "Write OK • expires in 3 min")
                if ticket == version && live && !saved.blank {
                    schedule(Double(saved.renewAt - now()))
                }
            }
            invalidReplies = 0
            sync.backoff = 2
        } catch {
            guard !Task.isCancelled else { return }
            let failure = error as? Failure ?? .retry(nil)
            switch failure {
            case .invalid:
                if let submitted { sync.unconfirmed = submitted }
                let phase = submitted.map { $0.blank ? "clear" : "write" } ?? "read"
                invalidReplies += 1
                message = "Unexpected Slack \(phase) response"
                if invalidReplies <= 2 && live && ticket == version {
                    let wait = max(2 * invalidReplies, sync.allowedAt - now())
                    message += " • recheck in \(wait)s"
                    schedule(Double(wait))
                }
            case .retry(let delay):
                if delay == nil, let submitted { sync.unconfirmed = submitted }
                sync.failed(now: now(), retryAfter: delay)
                message = (delay == nil ? "Slow response or network error" : "Rate limited") + " • retry in \(sync.retryAt - now())s"
                if live && ticket == version { schedule(Double(sync.retryAt - now())) }
            default:
                if failure.requiresVerification {
                    enabled = false
                    invalidateAccount()
                }
                message = failure.label
            }
            report(message)
        }
    }
}
