import Foundation

enum Playback: Equatable {
    case playing(String, String), idle(String), unknown
    init(_ fields: [String]) {
        switch fields.first {
        case "paused", "closed", "stopped": self = .idle(fields[0])
        case "playing" where fields.count >= 3:
            let pair = Array(fields[1...2])
            guard pair.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { self = .unknown; return }
            self = .playing(pair[0], pair[1])
        default: self = .unknown
        }
    }
}

struct Reading {
    let playback: Playback
    let state: String
    let error: Int?

    init(_ fields: [String]) {
        playback = Playback(fields)
        state = fields.first ?? "unknown"
        error = (state == "unavailable" || (fields.count == 4 && fields[1].isEmpty))
            ? fields.last.flatMap(Int.init) : nil
    }
}

// Keep the last complete event across partial notifications and refreshes.
// A new Music process starts with no evidence from the old process.
struct MusicEvidence {
    private var expected: Playback?
    private var incomplete = false
    private var matched = false
    private var idleEvent = false

    mutating func wake() {
        // Music may have changed during sleep. Preserve unresolved conflicts.
        if !incomplete && (expected == nil || matched) { self = MusicEvidence() }
    }

    mutating func event(state: String?, title: String?, artist: String?) {
        if state == "Paused" || state == "Stopped" {
            idleEvent = true
            return
        }
        guard state == "Playing" else { return }
        idleEvent = false
        let event = Playback(["playing", title ?? "", artist ?? ""])
        if event == .unknown {
            incomplete = true
        } else {
            expected = event
            incomplete = false
            matched = false
        }
    }

    mutating func verify(_ result: Playback) -> Playback {
        guard case .playing = result else { return result }
        guard !idleEvent else { return .unknown }
        if let expected {
            // A partial event after an already confirmed track could be a skip.
            guard expected == result, !(incomplete && matched) else { return .unknown }
            matched = true
            incomplete = false
            return result
        }
        return incomplete ? .unknown : result
    }
}

func needsFollowUp(_ reading: Playback) -> Bool {
    reading == .unknown || reading == .idle("stopped")
}

enum MusicEmoji: String {
    case standard = ":musical_note:"
    case purple = ":slackmusic:"
    static let defaultChoice = MusicEmoji.purple
}

struct Status: Codable, Equatable {
    let status_text: String
    let status_emoji: String
    let status_expiration: Int
    static let empty = Status(status_text: "", status_emoji: "", status_expiration: 0)
    var blank: Bool { status_text.isEmpty && status_emoji.isEmpty }

    var renewAt: Int { status_expiration - 60 }

    static func song(_ title: String, _ artist: String, now: Int, emoji: MusicEmoji = .defaultChoice) -> Status {
        let full = "\(title) — \(artist)".components(separatedBy: .newlines).joined(separator: " ")
        var text = ""
        for character in full {
            if text.utf16.count + String(character).utf16.count > 100 { break }
            text.append(character)
        }
        return Status(status_text: text, status_emoji: emoji.rawValue, status_expiration: now + 180)
    }
}

enum Action: Equatable {
    case suspend, wait(Int), write(Status), idle
}

struct Sync {
    var emoji: MusicEmoji = .defaultChoice
    var owned: Status?
    var unconfirmed: Status?
    var pausedAt: Int?
    var suspended = false
    var nextWrite = 0
    var retryAt = 0
    var backoff = 2

    var clearAt: Int? { pausedAt.map { $0 + 30 } }
    var allowedAt: Int { max(nextWrite, retryAt) }

    mutating func observe(_ playback: Playback, now: Int) {
        switch playback {
        case .idle: pausedAt = pausedAt ?? now
        case .playing, .unknown: pausedAt = nil
        }
    }

    mutating func failed(now: Int, retryAfter: Int?) {
        retryAt = now + max(1, retryAfter ?? backoff)
        backoff = min(backoff * 2, 60)
    }

    mutating func decide(_ playback: Playback, remote: Status, now: Int) -> Action {
        if suspended { return .suspend }
        // An ambiguous write is evidence only after a fresh, exact read.
        if let attempted = unconfirmed {
            unconfirmed = nil
            if remote == attempted { owned = remote.blank ? nil : remote }
        }
        if let prior = owned, prior.status_expiration <= now && remote.blank { owned = nil }
        // An early clear is a manual override, even if Slack is now blank.
        guard owned.map({ remote == $0 }) ?? remote.blank else {
            suspended = true
            owned = nil
            return .suspend
        }
        let target: Status
        switch playback {
        case .unknown: return .idle
        case .idle:
            guard owned != nil, let deadline = clearAt else { return .idle }
            if now < deadline { return .wait(deadline) }
            target = .empty
        case let .playing(title, artist):
            target = .song(title, artist, now: now, emoji: emoji)
            guard !target.blank, !target.status_text.isEmpty else { return .idle }
            if let prior = owned, prior.status_text == target.status_text,
               prior.status_emoji == target.status_emoji, prior.renewAt > now {
                return .wait(prior.renewAt)
            }
        }
        if now < allowedAt { return .wait(allowedAt) }
        return .write(target)
    }
}
