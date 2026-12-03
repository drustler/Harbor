import Foundation
import Testing
@testable import HarborCore

@Test func findsOwnWorkingDirectory() throws {
    let cwd = try #require(processWorkingDirectory(pid: getpid()))
    #expect(cwd == realPath(URL(fileURLWithPath: FileManager.default.currentDirectoryPath)))
}

@Test func unknownProcessHasNoDirectory() {
    #expect(processWorkingDirectory(pid: 999_999) == nil)
}

@Test func realPathResolvesPrivateTmp() {
    #expect(realPath(URL(fileURLWithPath: "/tmp")) == "/private/tmp")
}

@Test func cdCommandQuotesAndClearsTheLine() {
    let cmd = shellCDCommand(to: URL(fileURLWithPath: "/opt/it's here"), home: URL(fileURLWithPath: "/Users/x"))
    #expect(cmd == "\u{15} cd -- '/opt/it'\\''s here'\r")
}

@Test func cdCommandShortensHome() {
    let home = URL(fileURLWithPath: "/Users/x")
    #expect(shellCDCommand(to: URL(fileURLWithPath: "/Users/x/My Docs"), home: home) == "\u{15} cd ~/'My Docs'\r")
    #expect(shellCDCommand(to: URL(fileURLWithPath: "/Users/x"), home: home) == "\u{15} cd ~\r")
    #expect(shellCDCommand(to: URL(fileURLWithPath: "/Users/xy"), home: home) == "\u{15} cd -- '/Users/xy'\r")
}

@Test func loginShellFallsBackToZsh() {
    let shell = loginShell()
    #expect(shell.hasPrefix("/"))
    #expect(FileManager.default.isExecutableFile(atPath: shell))
}
