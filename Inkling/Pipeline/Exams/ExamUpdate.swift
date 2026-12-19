import Foundation

struct ExamUpdate: Identifiable {
    var id: UUID { previous.id }
    let previous: Exam
    let incoming: [Exam.Question]
    var links: [UUID: UUID] = [:]

    init(previous: Exam, incoming: [Exam.Question]) {
        self.previous = previous
        self.incoming = incoming
        let old = Dictionary(grouping: previous.questions, by: \.matchKey)
        let new = Dictionary(grouping: incoming, by: \.matchKey)
        for (key, items) in new where !key.isEmpty && items.count == 1 {
            if let matches = old[key], matches.count == 1 {
                links[items[0].id] = matches[0].id
            }
        }
    }

    func merged() -> Exam {
        var exam = previous
        exam.revisionID = UUID()
        let old = Dictionary(uniqueKeysWithValues: previous.questions.map { ($0.id, $0) })
        exam.questions = incoming.map { item in
            guard let id = links[item.id], var saved = old[id] else { return item }
            saved.text = item.text
            saved.ticket = item.ticket
            return saved
        }
        return exam
    }
}
