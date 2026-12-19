import SwiftUI
import UniformTypeIdentifiers

struct ExamView: View {
    let subject: SubjectRecord
    @Environment(\.dismiss) private var dismiss
    @State private var exams: [Exam] = []
    @State private var editing = false
    @State private var title = ""
    @State private var input = ""
    @State private var edited: [Exam.Question]?
    @State private var reviewing = false
    @State private var warnings: [String] = []
    @State private var importing: Task<Void, Never>?
    @State private var automatic = false
    @State private var selected = Set<UUID>()
    @State private var candidates: [Exam.Question] = []
    @State private var replacing: Exam?
    @State private var comparison: ExamUpdate?
    @State private var ticketSize = 2
    @State private var active: Exam?
    @State private var progress = ExamProgress()
    @State private var revealed = false
    @State private var busy = false
    @State private var message: String?

    private var questions: [Exam.Question] { automatic ? candidates : (edited ?? Exam.parse(input)) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack {
                if editing || active != nil {
                    Button("Назад", systemImage: "chevron.left") {
                        importing?.cancel()
                        editing = false
                        active = replacing
                        replacing = nil
                        message = nil
                    }
                }
                VStack(alignment: .leading) {
                    Text(subject.name).foregroundStyle(.secondary)
                    Text(active?.title ?? replacing?.title ?? (editing ? "Новый экзамен" : "Экзамены")).font(.title2.bold())
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Закрыть") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Divider()
            if let message {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if let active {
                practice(active)
            } else if editing {
                editor
            } else {
                catalog
            }
        }
        .padding(Spacing.l)
        .frame(width: 720, height: 530, alignment: .topLeading)
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .onDisappear { importing?.cancel() }
        .onAppear { reload() }
        .sheet(item: $comparison) { change in
            ExamUpdateView(update: change, progress: progress) { updated in
                perform {
                    progress = try await ExamStore.shared.replace(change.previous, with: updated, expected: progress, in: subject.folder)
                    exams = exams.map { $0.id == updated.id ? updated : $0 }
                    editing = false
                    replacing = nil
                    revealed = false
                    active = updated
                }
            }
        }
        .sheet(isPresented: $reviewing) {
            ExamQuestionEditor(items: questions, original: automatic ? "" : input) { items in
                if automatic { candidates = items } else { edited = items }
            }
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do { try await action() }
            catch { message = error.localizedDescription }
        }
    }

    private func reload() {
        perform { exams = try await ExamStore.shared.list(subject.folder) }
    }

    private var catalog: some View {
        VStack {
            if exams.isEmpty {
                ContentUnavailableView("Начните подготовку", systemImage: "graduationcap",
                                       description: Text("Вставьте вопросы преподавателя или выберите лекции."))
            } else {
                List(exams) { exam in
                    Button {
                        perform {
                            progress = try await ExamStore.shared.progress(exam, in: subject.folder)
                            revealed = false
                            active = exam
                        }
                    } label: {
                        HStack {
                            Text(exam.title).font(.headline)
                            Spacer()
                            Text("Вопросов: \(exam.questions.count)").foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                Button("Обновить") { reload() }
                Spacer()
                Button("Создать экзамен…") {
                    title = "Экзамен №\(exams.count + 1)"
                    input = ""
                    edited = nil
                    warnings = []
                    automatic = false
                    selected = Set(subject.lectures.map(\.id))
                    candidates = []
                    editing = true
                }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func importFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.pdf, .plainText, .image] + [UTType(filenameExtension: "docx")].compactMap { $0 }
        guard panel.runModal() == .OK else { return }
        let files = panel.urls
        message = nil
        importing = Task {
            defer { importing = nil }
            do {
                let result = try await ExamImport.load(files)
                try Task.checkCancellation()
                input += (input.isEmpty ? "" : "\n") + result.text
                warnings.append(contentsOf: result.warnings)
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    private var editor: some View {
        let draft = questions
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: Spacing.s) {
            if replacing != nil {
                Text("Загрузите новый список целиком. Перед сохранением можно проверить изменения.")
            } else {
                TextField("Название экзамена", text: $title)
                Picker("Источник", selection: $automatic) {
                    Text("Вопросы преподавателя").tag(false)
                    Text("Автоматически").tag(true)
                }.pickerStyle(.segmented)
            }
            HStack {
                if automatic {
                    VStack {
                        List(subject.lectures, selection: $selected) { lecture in
                            Text(lecture.meta.topic)
                        }.onChange(of: selected) { candidates = [] }
                        Button("Собрать из выбранных лекций") {
                            perform {
                                candidates = try await ExamStore.shared.automatic(subject.lectures.filter { selected.contains($0.id) })
                                if candidates.isEmpty { message = "В выбранных лекциях нет готовых вопросов или тестов." }
                            }
                        }.disabled(selected.isEmpty)
                    }
                } else {
                    VStack(alignment: .leading) {
                        if let importing {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text("Чтение файлов…")
                                Button("Отменить") { importing.cancel() }
                            }
                        } else if edited == nil {
                            Button("Добавить файлы…", systemImage: "doc.badge.plus") { importFiles() }
                            Text("PDF, DOCX, TXT или фото. Можно вставить список ниже.").foregroundStyle(.secondary)
                        } else {
                            Text("Исходный текст").font(.headline)
                            Button("Сбросить правки списка") { edited = nil }
                        }
                        if !warnings.isEmpty {
                            ScrollView { Text(warnings.joined(separator: "\n")).font(.callout) }.frame(maxHeight: 65)
                        }
                        TextEditor(text: $input).disabled(edited != nil || importing != nil)
                            .accessibilityLabel("Вопросы преподавателя")
                    }
                }
                Divider()
                List(draft) { item in Text(MathText.preview(item.label)).lineLimit(4) }
                    .frame(width: 320)
            }
            if !automatic && edited == nil, let warning = Exam.ticketWarning(input) {
                Label(warning, systemImage: "exclamationmark.triangle").font(.callout)
            }
            HStack {
                Text("Вопросов: \(draft.count)")
                Button("Править список…") { reviewing = true }.disabled(importing != nil)
                Spacer()
                let count = Set(draft.compactMap(\.ticket)).count
                if count > 0 { Text("Билетов: \(count)") }
                Button(replacing == nil ? "Создать и начать" : "Сравнить…") {
                    if let replacing {
                        comparison = ExamUpdate(previous: replacing, incoming: draft)
                        return
                    }
                    let exam = Exam(title: name, questions: draft)
                    perform {
                        try await ExamStore.shared.create(exam, in: subject.folder)
                        exams.insert(exam, at: 0)
                        editing = false
                        revealed = false
                        progress = ExamProgress()
                        active = exam
                    }
                }.disabled(name.isEmpty || draft.isEmpty || importing != nil).buttonStyle(.borderedProminent)
            }
        }
    }

    private func choose(_ exam: Exam, items: [Exam.Question]?, ticket: String? = nil, reset: Bool = false) {
        perform {
            var next = progress
            if reset { next.drawnTickets = nil }
            next.select(items, ticket: ticket)
            try await ExamStore.shared.save(next, for: exam, in: subject.folder)
            progress = next
            revealed = false
        }
    }

    private func ticketBar(_ exam: Exam) -> some View {
        let remaining = exam.tickets.filter { !(progress.drawnTickets ?? []).contains($0) }
        return HStack {
            if progress.ticketIDs != nil {
                if let number = progress.visible(in: exam).first?.ticket { Text("№\(number)").bold() }
                Button("Все вопросы") { choose(exam, items: nil) }
            }
            if exam.tickets.isEmpty {
                let size = min(ticketSize, exam.questions.count)
                Stepper("Вопросов: \(size)", value: $ticketSize, in: 1...exam.questions.count)
                Button("Вытянуть билет") { choose(exam, items: Array(exam.questions.shuffled().prefix(size))) }
            } else {
                Menu("Билеты (\(exam.tickets.count))") {
                    ForEach(exam.tickets, id: \.self) { number in
                        Button("Билет №\(number)") { choose(exam, items: exam.questions.filter { $0.ticket == number }, ticket: number) }
                    }
                }
                Button(remaining.isEmpty ? "Начать новый круг" : "Вытянуть билет") {
                    if let number = (remaining.isEmpty ? exam.tickets : remaining).randomElement() {
                        choose(exam, items: exam.questions.filter { $0.ticket == number }, ticket: number, reset: remaining.isEmpty)
                    }
                }
            }
            Spacer()
            Button("Обновить список…") {
                replacing = exam
                title = exam.title
                input = ""
                warnings = []
                edited = nil
                automatic = false
                active = nil
                editing = true
            }
        }
    }

    private func practice(_ exam: Exam) -> some View {
        let known = progress.ratings.values.filter { $0 == .known }.count
        let visible = progress.visible(in: exam)
        let current = visible.first { $0.id == progress.current } ?? (progress.ticketIDs == nil ? visible.first { progress.ratings[$0.id] == nil } : nil)
        return VStack(alignment: .leading, spacing: Spacing.m) {
            ticketBar(exam)
            ProgressView(value: Double(known), total: Double(exam.questions.count)) {
                Text("Вся программа · знаю \(known) из \(exam.questions.count) · Осталось оценить \(exam.questions.count - progress.ratings.count)")
            }
            HStack {
                List(visible) { item in
                    Button {
                        perform {
                            var next = progress
                            next.current = item.id
                            next.revision += 1
                            try await ExamStore.shared.save(next, for: exam, in: subject.folder)
                            progress = next
                            revealed = false
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(MathText.preview(item.label)).lineLimit(2)
                            Text(progress.ratings[item.id]?.rawValue ?? "Не изучено").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .listRowBackground(item.id == current?.id ? Color.accentColor.opacity(0.15) : Color.clear)
                }.frame(width: 240)
                if let current {
                    VStack(alignment: .leading, spacing: Spacing.l) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: Spacing.l) {
                                MathText(markdown: current.text, large: true)
                                if let answer = current.answer {
                                    Button(revealed ? "Скрыть ответ" : "Показать ответ") { revealed.toggle() }
                                    if revealed { MathText(markdown: answer) }
                                } else {
                                    Text("Ответьте своими словами и оцените себя.").foregroundStyle(.secondary)
                                }
                                ExamSourcesView(subject: subject, question: current).id(current.id)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.id(current.id)
                        HStack {
                            ForEach(ExamProgress.Rating.allCases, id: \.self) { rating in
                                Button(rating.rawValue) {
                                    perform {
                                        var next = progress
                                        next.rate(current, as: rating, in: exam)
                                        try await ExamStore.shared.save(next, for: exam, in: subject.folder)
                                        progress = next
                                        revealed = false
                                    }
                                }
                            }
                        }
                    }
                } else {
                    ContentUnavailableView(progress.ticketIDs == nil ? "Все вопросы пройдены" : "Билет пройден", systemImage: "checkmark.circle",
                                           description: Text("Выберите вопрос слева, чтобы повторить его."))
                }
            }
        }
    }
}
