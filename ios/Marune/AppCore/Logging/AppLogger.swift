import OSLog

enum AppLogger {
    static let persistence = Logger(
        subsystem: "com.parkgeon.Marune",
        category: "Persistence"
    )

    static let lifeStructure = Logger(
        subsystem: "com.parkgeon.Marune",
        category: "LifeStructure"
    )

    static let projects = Logger(
        subsystem: "com.parkgeon.Marune",
        category: "Projects"
    )

    static let routines = Logger(
        subsystem: "com.parkgeon.Marune",
        category: "Routines"
    )

    static let schedule = Logger(
        subsystem: "com.parkgeon.Marune",
        category: "Schedule"
    )

    static let calendarImport = Logger(
        subsystem: "com.parkgeon.Marune",
        category: "CalendarImport"
    )
}
