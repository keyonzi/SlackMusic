import AppKit

struct Probe {
    let script = NSAppleScript(source: """
    with timeout of 3 seconds
        tell application "Music"
            set s to player state as text
            if s is "stopped" then return {s}
            try
                set t to current track
                set n to name of t
                set a to artist of t
                set p to player position
                if (player state as text) is not s or name of current track is not n or artist of current track is not a then return {"changing"}
                return {s, n, a, p as text}
            on error number e
                return {s, "", "", e as text}
            end try
        end tell
    end timeout
    """)!
    func read() -> [String] {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty else { return ["closed"] }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        guard error == nil, result.numberOfItems > 0 else { return ["unavailable", String(describing: error?["NSAppleScriptErrorNumber"] ?? "?")] }
        return (1...result.numberOfItems).map { result.atIndex($0)?.stringValue ?? "" }
    }
}

// NSAppleScript runs on the main thread of a short-lived copy of this
// executable. The parent stays responsive even during Automation prompts.
// The pipe carries Music fields only. No files, shell or persistent helper.
enum MusicReader {
    static func runOnce() {
        // Bound even a hung Automation request or an abandoned helper.
        alarm(12)
        if let data = try? JSONEncoder().encode(Probe().read()) {
            FileHandle.standardOutput.write(data)
        }
    }

    static func read() async -> Reading {
        await run(Process())
    }

    static func run(_ child: Process) async -> Reading {
        let output = Pipe()
        child.standardOutput = output
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--music-read"]
        do {
            try Task.checkCancellation()
            try child.run()
        } catch {
            return Reading(["unavailable"])
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    let bytes = output.fileHandleForReading.readDataToEndOfFile()
                    child.waitUntilExit()
                    let fields = try? JSONDecoder().decode([String].self, from: bytes)
                    continuation.resume(returning: Reading(fields ?? ["unavailable"]))
                }
            }
        } onCancel: {
            if child.isRunning { child.terminate() }
        }
    }
}
