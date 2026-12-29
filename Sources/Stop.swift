import AppKit

// Never select a process by name alone. Match this build's actual bundle path.
let target = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    .appendingPathComponent("SlackMusic.app").resolvingSymlinksInPath()
let matches = NSRunningApplication.runningApplications(withBundleIdentifier: "local.personal.SlackMusic")
    .filter { $0.bundleURL?.resolvingSymlinksInPath().path == target.path }
for app in matches {
    guard app.forceTerminate() else { print("Unable to stop SlackMusic. Use Activity Monitor."); exit(1) }
}
print(matches.isEmpty ? "No running copy found for this build." : "Requested forced quit of this SlackMusic build.")
