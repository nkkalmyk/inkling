import PDFKit
import AppKit
import Foundation
import Testing
@testable import Inkling

@Suite("Экзамены")
struct ExamTests {
    @Test func documents() async throws {
        let dir = try TempDir()
        let txt = dir.url.appending(path: "questions.txt")
        let word = dir.url.appending(path: "questions.docx")
        try "1. Пределы\nи доказательство".write(to: txt, atomically: true, encoding: .utf8)
        let line = NSAttributedString(string: "2. Найдите $x^2 + 3.14$")
        let data = try line.data(from: NSRange(location: 0, length: line.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        try data.write(to: word)
        let result = try await ExamImport.load([txt, word])
        #expect(Exam.parse(result.text).map(\.text) == ["1. Пределы\nи доказательство", line.string])
        #expect(!result.warnings.isEmpty)
        try "  ".write(to: txt, atomically: true, encoding: .utf8)
        await #expect(throws: ExamImport.Failure.self) { try await ExamImport.load([txt]) }
    }

    @Test func mixedPDF() async throws {
        let dir = try TempDir()
        let pdf = dir.url.appending(path: "questions.pdf")
        try LiteratureIndexerTests().makePDF(at: pdf)
        let result = try await ExamImport.load([pdf])
        #expect(result.text.components(separatedBy: "Первый закон").count == 2, "\(result.text.prefix(200))")
        #expect(result.text.localizedCaseInsensitiveContains("потенциал"))
        let page = try #require(PDFDocument(url: pdf)?.page(at: 1))
        let image = try #require(PageTextExtractor.render(page, bounds: page.bounds(for: .mediaBox), longSide: 1600))
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        let photo = dir.url.appending(path: "questions.png")
        try png.write(to: photo)
        let recognized = try await ExamImport.load([photo])
        #expect(recognized.text.localizedCaseInsensitiveContains("потенциал"))
    }

    @Test func parse() {
        #expect(ExamImport.repairLayer("ĸод заĸон $ĸ + 1$") == "код закон $ĸ + 1$")
        #expect(Exam.parse("2.1 Теория\n2.2 Примеры\n3.14 + 2").count == 2)
        #expect(Exam.parse("   \n ").isEmpty)
        #expect(Exam.parse("Первый\nВторой").count == 2)
        let questions = Exam.parse("1. Теорема\nи доказательство\n2) Вычислить\n3.14 + 2")
        #expect(questions.map(\.text) == ["1. Теорема\nи доказательство", "2) Вычислить\n3.14 + 2"])
    }

    @Test func resume() async throws {
        let dir = try TempDir()
        let store = ExamStore()
        let exam = Exam(title: "Зачёт", questions: Exam.parse("Первый\nВторой"))
        try await store.create(exam, in: dir.url)
        var progress = try await store.progress(exam, in: dir.url)
        progress.rate(exam.questions[0], as: .known, in: exam)
        try await store.save(progress, for: exam, in: dir.url)
        let reopened = ExamStore()
        let saved = try await reopened.list(dir.url)
        let restored = try await reopened.progress(try #require(saved.first), in: dir.url)
        #expect(restored.current == exam.questions[1].id)
        #expect(restored.ratings == [exam.questions[0].id: .known])
        await #expect(throws: ExamStore.Failure.self) {
            try await store.save(progress, for: exam, in: dir.url)
        }
    }

    @Test func automatic() async throws {
        let dir = try TempDir()
        let library = LibraryStore(root: dir.url)
        var lectures: [LectureRecord] = []
        for topic in ["Пределы", "Ряды"] {
            let lecture = try library.createLecture(subject: "Анализ", topic: topic, date: CalendarDate(Date()))
            let study = StudyMaterials(summary: [], terms: [], questions: [
                .init(id: "q1", type: .understanding, difficulty: .easy, question: topic, answer: "Ответ", solution: nil)
            ], quiz: [.init(id: "z1", question: "Общий", options: ["Да", "Нет"], correctIndex: 1, explanation: "Почему")], flashcards: [])
            try AtomicFile.writeJSON(study, to: StudyStore(folder: lecture.folder).studyURL)
            lectures.append(lecture)
        }
        let items = try await ExamStore().automatic(lectures)
        #expect(items.map(\.text) == ["Пределы", "Ряды", "Общий\n1. Да\n2. Нет"])
        #expect(items.last?.answer == "Нет\n\nПочему")
        #expect(Set(items.map(\.id)).count == 3)
    }
}

extension ExamTests {
    @Test func ticketRoundTrip() async throws {
        let dir = try TempDir()
        let store = ExamStore()
        let exam = Exam(title: "Экзамен", questions: Exam.parse("""
        Билет № 01
        1. Пределы
        Доказательство
        2. Производные
        ЭКЗАМЕНАЦИОННЫЙ БИЛЕТ 2:
        1. Интеграл
        """))
        #expect(exam.tickets == ["01", "2"])
        try #require(exam.questions.count == 3)
        #expect(exam.questions[0].text == "1. Пределы\nДоказательство")
        try await store.create(exam, in: dir.url)
        var state = ExamProgress()
        state.select(Array(exam.questions.prefix(2)), ticket: "01")
        try await store.save(state, for: exam, in: dir.url)
        state.rate(exam.questions[0], as: .known, in: exam)
        try await store.save(state, for: exam, in: dir.url)
        var restored = try await ExamStore().progress(exam, in: dir.url)
        #expect(restored.visible(in: exam).count == 2)
        #expect(restored.current == exam.questions[1].id)
        restored.rate(exam.questions[1], as: .unknown, in: exam)
        #expect(restored.current == nil)
        #expect(restored.drawnTickets == ["01"])
    }

    @Test func replaceAndArchive() async throws {
        let dir = try TempDir()
        let store = ExamStore()
        let exam = Exam(title: "Сессия", questions: Exam.parse("1. Первая\n2. Вторая\n3. Третья"))
        try await store.create(exam, in: dir.url)
        var before = ExamProgress()
        for question in exam.questions.prefix(2) {
            before.rate(question, as: .known, in: exam)
            try await store.save(before, for: exam, in: dir.url)
        }
        let change = ExamUpdate(previous: exam, incoming: Exam.parse("Билет №5\n1. Третья\n2. Новая\n3. Первая"))
        #expect(change.links.count == 2)
        let updated = change.merged()
        let after = try await store.replace(exam, with: updated, expected: before, in: dir.url)
        #expect(after.ratings == [updated.questions[2].id: .known])
        #expect(after.current == updated.questions[0].id)
        #expect(updated.tickets == ["5"])
        let reopened = try await store.list(dir.url)
        #expect(reopened.first?.revisionID == updated.revisionID)
        let restored = try await store.progress(updated, in: dir.url)
        #expect(restored.ratings == after.ratings)
        await #expect(throws: ExamStore.Failure.self) { try await store.progress(exam, in: dir.url) }
        let archive = dir.url.appending(path: "_exams/\(exam.id)/progress.json")
        #expect(try AtomicFile.readJSON(ExamProgress.self, from: archive).ratings == before.ratings)
    }

    @Test func repeatedQuestionNeedsChoice() {
        let old = Exam(title: "Тест", questions: Exam.parse("1. Ряд\n2. Ряд"))
        let draft = Exam.parse("3. Ряд")
        var update = ExamUpdate(previous: old, incoming: draft)
        #expect(update.links.isEmpty)
        update.links[draft[0].id] = old.questions[1].id
        #expect(update.merged().questions.first?.id == old.questions[1].id)
    }

    @MainActor @Test func materials() async throws {
        let dir = try TempDir()
        let name = "exam-tests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.literatureEnabled = true
        settings.literatureSubjectCollections = ["Химия": "Книги"]
        let url = dir.url.appending(path: "index.sqlite")
        let index = try LiteratureStore(url: url)
        let book = try await index.upsertBook(path: "/sample.pdf", title: "Задачник", subject: "Книги", size: 1, mtime: 1, pages: 8)
        try await index.add(pages: [(7, "Электродный потенциал определяется уравнением Нернста.", "layer")], book: book)
        let center = LiteratureCenter(settings: settings, storeURL: url)
        let results = try await center.examPassages(subject: "Химия", topic: "Уравнение Нернста")
        #expect(results.first?.page == 7)
        #expect(try await center.examPassages(subject: "Алгебра", topic: "Уравнение Нернста").isEmpty)
    }
}
