import Foundation

actor ExamStore {
    static let shared = ExamStore()

    enum Failure: LocalizedError {
        case invalid, changed, downloading
        var errorDescription: String? {
            switch self {
            case .invalid: "Формат экзамена не поддерживается или данные повреждены."
            case .changed: "Данные изменились. Откройте экзамен заново."
            case .downloading: "Файл загружается из iCloud. Повторите попытку позже."
            }
        }
    }

    func automatic(_ lectures: [LectureRecord]) throws -> [Exam.Question] {
        let groups = try lectures.map { lecture -> [Exam.Question] in
            let url = StudyStore(folder: lecture.folder).studyURL
            guard ICloud.availability(of: url) != .missing else { return [] }
            let study = try read(StudyMaterials.self, url)
            return study.questions.map {
                Exam.Question(text: $0.question, answer: [$0.answer, $0.solution].compactMap { $0 }.joined(separator: "\n\n"),
                              lectureID: lecture.id, sourceID: $0.id)
            } + study.quiz.compactMap { item in
                guard item.options.indices.contains(item.correctIndex) else { return nil }
                let options = item.options.enumerated().map { "\($0.offset + 1). \($0.element)" }
                return Exam.Question(text: ([item.question] + options).joined(separator: "\n"),
                                     answer: item.options[item.correctIndex] + "\n\n" + item.explanation,
                                     lectureID: lecture.id, sourceID: item.id)
            }
        }
        return Exam.interleave(groups)
    }

    private func read<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T {
        if ICloud.availability(of: url) == .notDownloaded {
            ICloud.startDownloading(url)
            throw Failure.downloading
        }
        guard !ICloud.hasConflicts(url) else { throw Failure.changed }
        return try AtomicFile.readJSON(type, from: url)
    }

    private func directory(_ subject: URL) -> URL { subject.appending(path: "_exams", directoryHint: .isDirectory) }

    func list(_ subject: URL) throws -> [Exam] {
        let root = directory(subject)
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        return try folders.compactMap { folder -> Exam? in
            guard let id = UUID(uuidString: folder.lastPathComponent) else { return nil }
            let exam = try read(Exam.self, folder.appending(path: "exam.json"))
            guard exam.schemaVersion == 1, exam.id == id, !exam.questions.isEmpty,
                  Set(exam.questions.map(\.id)).count == exam.questions.count else { throw Failure.invalid }
            return exam
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func create(_ exam: Exam, in subject: URL) throws {
        let files = FileManager.default
        let root = directory(subject)
        if !files.fileExists(atPath: root.path) {
            try files.createDirectory(at: root, withIntermediateDirectories: false)
        }
        let temp = root.appending(path: ".draft-\(UUID())")
        try files.createDirectory(at: temp, withIntermediateDirectories: false)
        do {
            try AtomicFile.writeJSON(exam, to: temp.appending(path: "exam.json"))
            try AtomicFile.writeJSON(ExamProgress(), to: temp.appending(path: exam.progressFile))
            try files.moveItem(at: temp, to: root.appending(path: exam.id.uuidString))
        } catch {
            try? files.removeItem(at: temp)
            throw error
        }
    }

    func progress(_ exam: Exam, in subject: URL) throws -> ExamProgress {
        let folder = directory(subject).appending(path: exam.id.uuidString)
        let latest = try read(Exam.self, folder.appending(path: "exam.json"))
        guard latest.id == exam.id, latest.revisionID == exam.revisionID else { throw Failure.changed }
        let url = folder.appending(path: exam.progressFile)
        let value = try read(ExamProgress.self, url)
        let ids = Set(exam.questions.map(\.id))
        guard value.schemaVersion == 1, value.revision >= 0, value.revision < Int.max,
              Set(value.ratings.keys).isSubset(of: ids), value.current.map(ids.contains) ?? true else { throw Failure.invalid }
        return value
    }

    func replace(_ previous: Exam, with exam: Exam, expected: ExamProgress, in subject: URL) throws -> ExamProgress {
        let ids = Set(exam.questions.map(\.id))
        guard previous.id == exam.id, let revision = exam.revisionID, revision != previous.revisionID,
              !ids.isEmpty, ids.count == exam.questions.count else { throw Failure.invalid }
        var next = try progress(previous, in: subject)
        guard next.revision == expected.revision else { throw Failure.changed }
        next.ratings = next.ratings.filter { ids.contains($0.key) }
        next.current = next.current.flatMap { ids.contains($0) ? $0 : nil }
        next.ticketIDs = nil
        next.completed = nil
        next.drawnTickets = nil
        next.revision += 1
        let folder = directory(subject).appending(path: exam.id.uuidString)
        // Старая программа ссылается на прежний прогресс до атомарной замены exam.json.
        try AtomicFile.writeJSON(previous, to: folder.appending(path: "archive-\(revision).json"))
        try AtomicFile.writeJSON(next, to: folder.appending(path: exam.progressFile))
        try AtomicFile.writeJSON(exam, to: folder.appending(path: "exam.json"))
        return next
    }

    func save(_ value: ExamProgress, for exam: Exam, in subject: URL) throws {
        let old = try progress(exam, in: subject)
        guard old.revision == value.revision - 1 else { throw Failure.changed }
        try AtomicFile.writeJSON(value, to: directory(subject).appending(path: exam.id.uuidString).appending(path: exam.progressFile))
    }
}
