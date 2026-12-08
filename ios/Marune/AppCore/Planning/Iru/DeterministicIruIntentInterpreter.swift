import Foundation

/// Conservative local interpreter. It only resolves exact known titles and
/// explicit Korean policy words. Ambiguity becomes one clarification question;
/// no inferred value is allowed to enter planning before confirmation.
struct DeterministicIruIntentInterpreter: IruIntentInterpreting, Sendable {
    func interpret(
        _ request: IruIntentInterpretationRequest
    ) async -> IruIntentInterpretation {
        let text = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return .clarificationNeeded(IruClarification(
                originalText: request.text,
                question: "이번 주에 어떤 목표를 조정할지 알려 주세요.",
                candidateSources: []
            ))
        }
        if text == "계획" || text.contains("계획 맞춰") || text.contains("계획해") {
            return .planningRequest
        }

        let catalog = request.catalog.sorted { $0.id < $1.id }
        let matched = catalog.filter { text.localizedCaseInsensitiveContains($0.title) }
        guard !matched.isEmpty else {
            return .clarificationNeeded(IruClarification(
                originalText: request.text,
                question: "어떤 프로젝트나 루틴인지 하나만 골라 주세요.",
                candidateSources: catalog.map(\.source)
            ))
        }
        let duplicatedTitles = Dictionary(grouping: matched, by: { $0.title })
            .filter { $0.value.count > 1 }
        guard duplicatedTitles.isEmpty else {
            return .clarificationNeeded(IruClarification(
                originalText: request.text,
                question: "같은 이름의 항목이 여러 개예요. 어느 항목인지 하나만 골라 주세요.",
                candidateSources: matched.map(\.source)
            ))
        }

        do {
            var items: [IruIntentDraftItem] = []
            for item in matched {
                let localText = clause(
                    containing: item.title,
                    in: text,
                    knownTitles: matched.map(\.title)
                )
                let policy = try policy(
                    text: localText,
                    current: item.currentPolicy
                )
                items.append(IruIntentDraftItem(
                    source: item.source,
                    title: item.title,
                    policy: policy
                ))
            }
            return .weeklyDirection(try IruIntentDraft(
                originalText: text,
                items: items
            ))
        } catch let clarification as InterpreterClarification {
            return .clarificationNeeded(IruClarification(
                originalText: request.text,
                question: clarification.question,
                candidateSources: matched.map(\.source)
            ))
        } catch {
            return .clarificationNeeded(IruClarification(
                originalText: request.text,
                question: "목표를 조금 더 구체적으로 알려 주세요.",
                candidateSources: matched.map(\.source)
            ))
        }
    }

    private func policy(
        text: String,
        current: CommitmentPolicy
    ) throws -> CommitmentPolicy {
        let numericText = normalizedNumericUnits(text)
        let strength: CommitmentStrength
        if containsAny(text, ["반드시", "무조건", "꼭 지켜"]) {
            strength = .required
        } else if containsAny(text, ["여유", "남으면", "시간 되면"]) {
            strength = .optional
        } else {
            strength = .intended
        }
        let role: CommitmentRole = containsAny(
            text,
            ["집중", "제일 많이", "우선"]
        ) ? .focus : .maintain

        let occurrenceMinimum = firstNumber(in: numericText, pattern: "최소\\s*([0-9]+)\\s*(?:회|번)")
        let occurrenceValues = allNumbers(in: numericText, pattern: "([0-9]+)\\s*(?:회|번)")
        let hourMinimum = firstNumber(in: numericText, pattern: "최소\\s*([0-9]+)\\s*시간")
        let hourValues = allNumbers(in: numericText, pattern: "([0-9]+)\\s*시간")

        let target: AllocationTargetIntent
        if !occurrenceValues.isEmpty {
            target = try makeTarget(
                values: occurrenceValues,
                minimum: occurrenceMinimum,
                amount: { try TargetAmount.occurrences($0) },
                current: current.allocationTarget
            )
        } else if !hourValues.isEmpty {
            target = try makeTarget(
                values: hourValues,
                minimum: hourMinimum,
                amount: { TargetAmount.duration(try PlanningDuration(minutes: $0 * 60)) },
                current: current.allocationTarget
            )
        } else if containsAny(text, ["몇 번", "어느 정도", "좀 "]) {
            throw InterpreterClarification(question: "이번 주에는 어느 정도를 원하세요?")
        } else {
            target = current.allocationTarget
        }
        return CommitmentPolicy(
            strength: strength,
            role: role,
            horizon: .weekly,
            allocationTarget: target
        )
    }

    private func makeTarget(
        values: [Int],
        minimum: Int?,
        amount: (Int) throws -> TargetAmount,
        current: AllocationTargetIntent
    ) throws -> AllocationTargetIntent {
        guard let minimum else {
            return .desired(try amount(values.max() ?? 0))
        }
        let explicitDesired = values.filter { $0 != minimum }.max()
            ?? current.desired.flatMap(integerValue)
        guard let explicitDesired else {
            throw InterpreterClarification(question: "최소량과 함께 목표량도 알려 주세요.")
        }
        return .band(try AllocationTargetBand(
            minimum: amount(minimum),
            desired: amount(explicitDesired)
        ))
    }

    private func integerValue(_ amount: TargetAmount) -> Int? {
        switch amount {
        case .occurrences(let value): value.value
        case .duration(let value) where value.minutes.isMultiple(of: 60):
            value.minutes / 60
        default: nil
        }
    }

    private func clause(
        containing title: String,
        in text: String,
        knownTitles: [String]
    ) -> String {
        let sentences = text.components(
            separatedBy: CharacterSet(charactersIn: "\n.。")
        )
        guard let sentence = sentences.first(where: {
            $0.localizedCaseInsensitiveContains(title)
        }) else { return text }
        let pieces = sentence.split(separator: ",", omittingEmptySubsequences: false)
            .map(String.init)
        guard let start = pieces.firstIndex(where: {
            $0.localizedCaseInsensitiveContains(title)
        }) else { return sentence }
        var selected: [String] = []
        for piece in pieces[start...] {
            if !selected.isEmpty,
               knownTitles.contains(where: {
                   $0 != title && piece.localizedCaseInsensitiveContains($0)
               }) {
                break
            }
            selected.append(piece)
        }
        return selected.joined(separator: ",")
    }

    private func containsAny(_ text: String, _ values: [String]) -> Bool {
        values.contains { text.localizedCaseInsensitiveContains($0) }
    }

    /// Normalizes only explicit Korean quantity words immediately followed by
    /// a supported planning unit. It is deliberately not a general-language
    /// number parser, so unsupported or ambiguous wording still clarifies.
    private func normalizedNumericUnits(_ text: String) -> String {
        let values: [(String, Int)] = [
            ("하나", 1), ("둘", 2), ("셋", 3), ("넷", 4),
            ("다섯", 5), ("여섯", 6), ("일곱", 7), ("여덟", 8),
            ("아홉", 9), ("열", 10),
            ("한", 1), ("두", 2), ("세", 3), ("네", 4),
        ]
        return values.reduce(text) { partial, entry in
            ["회", "번", "시간"].reduce(partial) { value, unit in
                value
                    .replacingOccurrences(
                        of: "\(entry.0) \(unit)",
                        with: "\(entry.1) \(unit)"
                    )
                    .replacingOccurrences(
                        of: "\(entry.0)\(unit)",
                        with: "\(entry.1)\(unit)"
                    )
            }
        }
    }

    private func firstNumber(in text: String, pattern: String) -> Int? {
        allNumbers(in: text, pattern: pattern).first
    }

    private func allNumbers(in text: String, pattern: String) -> [Int] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let valueRange = Range(match.range(at: 1), in: text) else { return nil }
            return Int(text[valueRange])
        }
    }
}

private struct InterpreterClarification: Error {
    let question: String
}
