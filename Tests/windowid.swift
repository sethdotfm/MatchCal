// Prints the CGWindowID of the largest on-screen window owned by the given pid.
import CoreGraphics
import Foundation
let pid = Int32(CommandLine.arguments[1])!
let list = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
let mine = list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
let best = mine.max { a, b in
    ((a[kCGWindowBounds as String] as? [String: Double])?["Height"] ?? 0) < ((b[kCGWindowBounds as String] as? [String: Double])?["Height"] ?? 0)
}
if let n = best?[kCGWindowNumber as String] { print(n) } else { exit(1) }
