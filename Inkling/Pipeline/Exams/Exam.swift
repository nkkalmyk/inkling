import Foundation

struct Exam: Codable, Identifiable, Sendable {
    struct Question: Codable, Identifiable, Sendable {
        var id = UUID()
        var text: String
        var answer: String?
        var lectureID: UUID?
        var sourceID: String?
        var ticket: String?

        var matchKey: String {
            text.replacing(/^\s*(?:\d+\.\d+[.)]?\s+(?=\p{L})|\d+[.)](?=\s|\p{L})|[•-]\s+)/, with: "")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }

    var schemaVersion = 1
    var id = UUID()
    var title: String
    var questions: [Question]
    var revisionID: UUID?

    var progressFile: String { revisionID.map { "progress-\($0).json" } ?? "progress.json" }

    var tickets: [String] {
        var seen = Set<String>()
        return questions.compactMap(\.ticket).filter { seen.insert($0).inserted }
    }

    private static func ticketNumber(_ line: String) -> String? {
        let heading = /^(?:экзаменационный\s+)?билет\s*(?:№|#|N)?\s*(\d+)\s*[.:)]?\s*$/.ignoresCase()
        return line.wholeMatch(of: heading).map { String($0.1) }
    }

    static func ticketWarning(_ text: String) -> String? {
        var seen = Set<String>()
        var empty = false
        for line in text.split(whereSeparator: \.isNewline) {
            let clean = line.trimmingCharacters(in: .whitespaces)
            guard !clean.isEmpty else { continue }
            if let number = ticketNumber(clean) {
                if empty { return "Есть пустой билет. В программу попадут только билеты с вопросами." }
                if !seen.insert(number).inserted { return "Номер билета повторяется. Вопросы с одинаковым номером билета объединятся." }
                empty = true
            } else { empty = false }
        }
        return empty ? "Последний билет пуст. Добавьте вопросы." : nil
    }

    static func parse(_ text: String) -> [Question] {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let marker = /^([0-9]+[.)]|[0-9]+\.[0-9]+[.)]?\s+(?=\p{L})|[•-])(?=\s|\p{L})/

        var ticket: String?
        var block: [String] = []
        var result: [Question] = []
        func flush() {
            let numbered = block.contains { $0.contains(marker) }
            for (index, line) in block.enumerated() {
                if numbered, index > 0, !line.contains(marker) {
                    result[result.count - 1].text += "\n" + line
                } else {
                    result.append(Question(text: line, ticket: ticket))
                }
            }
            block.removeAll()
        }
        for line in lines {
            if let number = ticketNumber(line) {
                flush()
                ticket = number
            } else {
                block.append(line)
            }
        }
        flush()
        return result
    }

    static func interleave(_ groups: [[Question]]) -> [Question] {
        var seen = Set<String>()
        var output: [Question] = []
        for index in 0..<(groups.map(\.count).max() ?? 0) {
            for group in groups where index < group.count {
                let item = group[index]
                let key = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty, seen.insert(key).inserted { output.append(item) }
            }
        }
        return output
    }
}

struct ExamProgress: Codable, Sendable {
    enum Rating: String, Codable, CaseIterable {
        case unknown = "Не знаю", repeatLater = "Повторить", known = "Знаю"
    }

    var schemaVersion = 1
    var revision = 0
    var ratings: [UUID: Rating] = [:]
    var current: UUID?
    var ticketIDs: [UUID]?
    var drawnTickets: [String]?
    var completed: [UUID]?

    func visible(in exam: Exam) -> [Exam.Question] {
        guard let ticketIDs else { return exam.questions }
        let byID = Dictionary(uniqueKeysWithValues: exam.questions.map { ($0.id, $0) })
        return ticketIDs.compactMap { byID[$0] }
    }

    mutating func select(_ items: [Exam.Question]?, ticket: String? = nil) {
        ticketIDs = items?.map(\.id)
        completed = nil
        current = items?.first?.id
        if let ticket, drawnTickets?.contains(ticket) != true { drawnTickets = (drawnTickets ?? []) + [ticket] }
        revision += 1
    }

    mutating func rate(_ question: Exam.Question, as rating: Rating, in exam: Exam) {
        ratings[question.id] = rating
        if ticketIDs != nil {
            var done = Set(completed ?? [])
            done.insert(question.id)
            completed = Array(done)
            current = ticketIDs?.first { !done.contains($0) }
        } else {
            current = exam.questions.first { ratings[$0.id] == nil }?.id
        }
        revision += 1
    }
}
