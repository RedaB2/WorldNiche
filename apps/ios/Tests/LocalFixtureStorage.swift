#if !os(macOS)
#error("Local fixture storage is for standalone macOS checks only")
#endif

import Foundation

// Shadow these Foundation options only in local, synthetic test executables.
// A locked Mac denies new writes with complete protection and cannot reopen
// files protected unless open. Keep atomic writes and the real filesystem.
// CI, the app and simulator builds never compile this file.
extension Data.WritingOptions {
    static let completeFileProtection: Self = .completeFileProtectionUntilFirstUserAuthentication
    static let completeFileProtectionUnlessOpen: Self = .completeFileProtectionUntilFirstUserAuthentication
}
