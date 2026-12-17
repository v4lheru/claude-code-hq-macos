// Source/FreezeWatch.swift
// Notices when HQ's window has stopped responding and lets the login job start a fresh copy.
// A frozen HQ also holds back any approval it is showing; quitting hands those back to Claude.
// Started once from applicationDidFinishLaunching in HQ.swift.
import Foundation
import os

final class FreezeWatch {
    private let limit: TimeInterval
    private let every: TimeInterval
    private let frozen: () -> Void

    /// `frozen` runs on a background thread, once per freeze, after the main thread ignored a ping for `limit` seconds.
    init(limit: TimeInterval = 30, every: TimeInterval = 5, frozen: @escaping () -> Void) {
        self.limit = limit
        self.every = every
        self.frozen = frozen
    }

    /// Pings the main thread instead of timing it: no false alarm from a throttled timer, and the clock stops while the Mac sleeps.
    func start() {
        Thread.detachNewThread { [self] in
            while true {
                Thread.sleep(forTimeInterval: every)
                let answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { answered.signal() }
                guard answered.wait(timeout: .now() + limit) == .timedOut,
                      answered.wait(timeout: .now() + 1) == .timedOut else { continue }
                frozen()
                answered.wait() // still the same freeze until the main thread answers
            }
        }
    }

    /// Quits only when the login job is there to reopen HQ; otherwise the owner would be left without it.
    static func restart() {
        let log = Logger(subsystem: "dev.v4lheru.claudecodehq", category: "freeze")
        guard LoginAgent().loaded else {
            log.error("freeze: the window stopped responding; not restarting, start with system is off")
            return
        }
        log.error("freeze: the window stopped responding; restarting HQ")
        _exit(1)
    }
}
