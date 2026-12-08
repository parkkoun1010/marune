#if DEBUG
import Foundation

struct Phase8CEventKitRuntimeCounts: Equatable, Sendable {
    var authorizationStatusReads = 0
    var fullAccessAuthorizationRequests = 0
    var calendarFetches = 0
    var eventFetches = 0
    var lastCalendarCount = 0
    var lastEventCount = 0
    var lastAllDayCount = 0
    var lastRecurringCount = 0

    let eventCreateAttempts = 0
    let eventSaveOrUpdateAttempts = 0
    let eventDeleteAttempts = 0
    let writeOnlyAuthorizationRequests = 0
}

actor Phase8CEventKitRuntimeAudit {
    static let shared = Phase8CEventKitRuntimeAudit()

    private var counts = Phase8CEventKitRuntimeCounts()

    func recordAuthorizationStatusRead() {
        counts.authorizationStatusReads += 1
        emit()
    }

    func recordFullAccessAuthorizationRequest() {
        counts.fullAccessAuthorizationRequests += 1
        emit()
    }

    func recordCalendarFetch(count: Int) {
        counts.calendarFetches += 1
        counts.lastCalendarCount = count
        emit()
    }

    func recordEventFetch(
        count: Int,
        allDayCount: Int,
        recurringCount: Int
    ) {
        counts.eventFetches += 1
        counts.lastEventCount = count
        counts.lastAllDayCount = allDayCount
        counts.lastRecurringCount = recurringCount
        emit()
    }

    func snapshot() -> Phase8CEventKitRuntimeCounts {
        counts
    }

    private func emit() {
        let line = "MARUNE_EVENTKIT_RUNTIME="
                + "status:\(counts.authorizationStatusReads),"
                + "fullAccessRequest:\(counts.fullAccessAuthorizationRequests),"
                + "calendarFetch:\(counts.calendarFetches),"
                + "eventFetch:\(counts.eventFetches),"
                + "calendarCount:\(counts.lastCalendarCount),"
                + "eventCount:\(counts.lastEventCount),"
                + "allDayCount:\(counts.lastAllDayCount),"
                + "recurringCount:\(counts.lastRecurringCount),"
                + "create:\(counts.eventCreateAttempts),"
                + "saveOrUpdate:\(counts.eventSaveOrUpdateAttempts),"
                + "delete:\(counts.eventDeleteAttempts),"
                + "writeOnlyRequest:\(counts.writeOnlyAuthorizationRequests)"
        FileHandle.standardError.write(Data("\(line)\n".utf8))
    }
}
#endif
