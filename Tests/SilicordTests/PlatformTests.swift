import Foundation
import Silicord
import Testing

@Test func runsOnSupportedPlatform() {
    #if os(macOS) && arch(arm64)
    let minimum = OperatingSystemVersion(majorVersion: 26, minorVersion: 6, patchVersion: 0)
    #expect(ProcessInfo.processInfo.isOperatingSystemAtLeast(minimum))
    #else
    Issue.record("Silicord tests must run on Apple Silicon macOS.")
    #endif
}
