import Darwin
import Foundation

/// Launch timing for `INK_LAUNCH_TRACE=1`: milliseconds since the process started, then quit once the note
/// list has been checked against the disk. Does nothing without the variable.
enum LaunchTrace {
    static let enabled = ProcessInfo.processInfo.environment["INK_LAUNCH_TRACE"] != nil

    static func mark(_ name: String) {
        guard enabled else { return }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return }
        let start = info.kp_proc.p_un.__p_starttime
        let began = Double(start.tv_sec) + Double(start.tv_usec) / 1e6
        let elapsed = (Date().timeIntervalSince1970 - began) * 1000
        FileHandle.standardError.write(Data("launch \(name) \(Int(elapsed)) ms\n".utf8))
    }

    /// Marks the next main-loop turn, after the list update has been rendered; quits after the scan.
    static func notesShown(_ source: String, count: Int) {
        guard enabled else { return }
        DispatchQueue.main.async {
            mark("\(source)(\(count))")
            if source == "scanned" { exit(0) }
        }
    }
}
