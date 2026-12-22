import Testing
@testable import Qlipper

@MainActor @Test func unlockOncePerLaunch() async {
    let lock = HistoryLock()
    let first = await lock.unlock { true }
    #expect(first)
    let again = await lock.unlock { Issue.record("Prompted twice"); return false }
    #expect(again)
    let relaunched = await HistoryLock().unlock { false }
    #expect(!relaunched)
}

@MainActor @Test func retryAfterCancellation() async {
    let lock = HistoryLock()
    let cancelled = await lock.unlock { throw CancellationError() }
    #expect(!cancelled)
    let denied = await lock.unlock { false }
    #expect(!denied)
    let retry = await lock.unlock {
        let duplicate = await lock.unlock { Issue.record("Overlapping prompt"); return true }
        #expect(!duplicate)
        return true
    }
    #expect(retry)
}
