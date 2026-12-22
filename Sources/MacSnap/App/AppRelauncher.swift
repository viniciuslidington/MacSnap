import Foundation

enum AppRelauncher {
    /// Wait for normal AppKit shutdown before opening the same bundle again.
    /// Pass the PID and path as arguments so paths with spaces require no shell interpolation.
    static func schedule(bundleURL: URL, processID: Int32) throws {
        guard bundleURL.isFileURL, bundleURL.pathExtension == "app", processID > 0 else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = [
            "-c",
            """
            attempts=0
            while /bin/kill -0 "$1" 2>/dev/null; do
                attempts=$((attempts + 1))
                [ "$attempts" -lt 300 ] || exit 1
                /bin/sleep 0.2
            done
            exec /usr/bin/open -n "$2"
            """,
            "macsnap-relaunch", String(processID), bundleURL.path
        ]
        try relaunch.run()
    }
}
