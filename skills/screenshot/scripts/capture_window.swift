import AppKit
import CoreGraphics
import Darwin
import Foundation
import ImageIO

struct Window {
    let id: UInt32
    let pid: pid_t
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func visibleWindows(bundleID: String) -> [Window] {
    let appPIDs = Set(NSRunningApplication
        .runningApplications(withBundleIdentifier: bundleID)
        .map(\.processIdentifier))
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.compactMap { entry in
        guard let pid = entry[kCGWindowOwnerPID as String] as? NSNumber,
              appPIDs.contains(pid.int32Value),
              let id = entry[kCGWindowNumber as String] as? NSNumber,
              (entry[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 else {
            return nil
        }
        return Window(id: id.uint32Value, pid: pid.int32Value)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
let usage = """
Usage:
  swift capture_window.swift status BUNDLE_ID
  swift capture_window.swift request-access BUNDLE_ID
  swift capture_window.swift list BUNDLE_ID
  swift capture_window.swift capture BUNDLE_ID WINDOW_ID OUTPUT.png
  swift capture_window.swift capture-front BUNDLE_ID OUTPUT.png [--delay SECONDS]
"""
if args == ["--help"] {
    print(usage)
    exit(0)
}
guard let command = args.first,
      (["status", "list", "request-access"].contains(command) && args.count == 2) ||
        (command == "capture" && args.count == 4) ||
        (command == "capture-front" && (args.count == 3 || args.count == 5)) else {
    fail(usage)
}

let bundleID = args[1]
if command == "request-access" {
    guard isatty(STDIN_FILENO) == 1,
          NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID else {
        fail("Run request-access yourself from the foreground terminal.")
    }
    if CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() {
        print("Screen Recording permission is available. Run capture-front separately.")
        exit(0)
    }
    fail("In System Settings → Privacy & Security → Screen & System Audio Recording, allow the application shown by macOS. Reopen it if prompted, then run status from the same terminal.")
}
if command == "status" {
    let running = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    print("Application visible to this process: \(running ? "running" : "not found")")
    print("On-screen windows: \(visibleWindows(bundleID: bundleID).count)")
    print("Screen Recording consent for this process: \(CGPreflightScreenCaptureAccess() ? "available" : "unavailable")")
    exit(0)
}
if command == "list" {
    let windows = visibleWindows(bundleID: bundleID)
    guard !windows.isEmpty else { fail("No on-screen windows for \(bundleID).") }
    for window in windows { print("\(window.id)\tPID \(window.pid)") }
    exit(0)
}

let id: UInt32
let outputPath: String
if command == "capture-front" {
    if args.count == 5 {
        guard args[3] == "--delay", let seconds = Int(args[4]), (1...15).contains(seconds) else {
            fail("Delay must be specified as --delay SECONDS, from 1 to 15.")
        }
        Thread.sleep(forTimeInterval: TimeInterval(seconds))
    }
    guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == bundleID else {
        fail("Bring \(bundleID) to the foreground and run this from its window.")
    }
    // Core Graphics lists on-screen windows from front to back.
    guard let window = visibleWindows(bundleID: bundleID).first(where: { $0.pid == app.processIdentifier }) else {
        fail("No visible window for the foreground application \(bundleID).")
    }
    id = window.id
    outputPath = args[2]
} else {
    guard let windowID = UInt32(args[2]), windowID != 0 else { fail("Invalid window ID.") }
    id = windowID
    outputPath = args[3]
}
let output = URL(fileURLWithPath: outputPath).standardizedFileURL
guard output.pathExtension.lowercased() == "png" else { fail("Output must end in .png.") }
let files = FileManager.default
guard !files.fileExists(atPath: output.path) else { fail("Output already exists: \(output.path)") }
guard visibleWindows(bundleID: bundleID).contains(where: { $0.id == id }) else {
    fail("Window \(id) is no longer visible or does not belong to \(bundleID). List again.")
}
guard CGPreflightScreenCaptureAccess() else {
    fail("Screen Recording permission is unavailable to this process. Use an authorized capture method.")
}

do {
    let temp = output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: temp) }
    let frame = temp.appendingPathComponent("frame.png")
    let capture = Process()
    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    capture.arguments = ["-x", "-o", "-a", "-l\(id)", "-tpng", frame.path]
    try capture.run()
    capture.waitUntilExit()
    guard capture.terminationStatus == 0,
          let source = CGImageSourceCreateWithURL(frame as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width > 0, image.height > 0 else {
        throw NSError(domain: "CaptureWindow", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "No readable PNG produced."])
    }
    try files.moveItem(at: frame, to: output)
    print("\(output.path) (\(image.width) × \(image.height))")
} catch {
    fail(error.localizedDescription)
}
