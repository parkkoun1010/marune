import Testing
@testable import Marune

@MainActor
func expectDomainError(
    _ expected: DomainValidationError,
    operation: () throws -> Void,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    do {
        try operation()
        Issue.record(
            "Expected domain error \(expected), but the operation succeeded.",
            sourceLocation: sourceLocation
        )
    } catch let error as DomainValidationError {
        #expect(error == expected, sourceLocation: sourceLocation)
    } catch {
        Issue.record(
            "Expected domain error \(expected), but received \(error).",
            sourceLocation: sourceLocation
        )
    }
}

@MainActor
func expectDomainError(
    _ expected: DomainValidationError,
    operation: () async throws -> Void,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    do {
        try await operation()
        Issue.record(
            "Expected domain error \(expected), but the operation succeeded.",
            sourceLocation: sourceLocation
        )
    } catch let error as DomainValidationError {
        #expect(error == expected, sourceLocation: sourceLocation)
    } catch {
        Issue.record(
            "Expected domain error \(expected), but received \(error).",
            sourceLocation: sourceLocation
        )
    }
}
