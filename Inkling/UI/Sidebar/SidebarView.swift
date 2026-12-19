import SwiftUI

/// Первая колонка: «Все лекции» и предметы. Лекции выбранного — в средней колонке (`LectureListView`).
struct SidebarView: View {
    @Environment(Library.self) private var library
    @AppStorage(ClassicInterface.key) private var classicInterface = false
    @Environment(SubjectExportCenter.self) private var subjectExport

    @State private var examSubject: SubjectRecord?

    static func lecturesCount(_ n: Int) -> String { UIFormat.count(n, "лекция", "лекции", "лекций") }

    var body: some View {
        List(selection: Binding<LibraryScope?>(get: { library.scope }, set: { if let scope = $0 { library.scope = scope } })) {
            let total = library.subjects.reduce(0) { $0 + $1.lectures.count }
            Label("Все лекции", systemImage: "tray.full")
                .badge(total)
                // Без явной подписи AppKit называет строку с бейджем числом: VoiceOver читал «6» вместо предмета.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Все лекции, \(Self.lecturesCount(total))")
                .tag(LibraryScope.all)
            Section("Предметы") {
                ForEach(library.subjects) { subject in
                    Label(subject.name, systemImage: "book.closed")
                        .badge(subject.lectures.count)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(subject.name), \(Self.lecturesCount(subject.lectures.count))")
                        .tag(LibraryScope.subject(subject.name))
                        .contextMenu { subjectMenu(subject) }
                        .dropDestination(for: String.self) { items, _ in
                            guard !classicInterface else { return false }
                            let ids = items.filter { $0.hasPrefix(Library.lectureDragPrefix) }
                                .compactMap { UUID(uuidString: String($0.dropFirst(Library.lectureDragPrefix.count))) }
                            return ids.map { library.moveLecture($0, toSubject: subject.name) }.contains(true)
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .sheet(item: $examSubject) { ExamView(subject: $0) }
        // ⌫ на выбранном предмете — «Удалить…» с тем же подтверждением, что и в контекстном меню.
        .onDeleteCommand { if case .subject(let name) = library.scope { library.requestDeleteSubject(name) } }
        .overlay {
            if library.subjects.isEmpty {
                ContentUnavailableView {
                    Label("Нет предметов", systemImage: "books.vertical")
                } description: {
                    Text("Предмет — это папка для лекций одного курса.")
                } actions: {
                    Button("Новый предмет…") { library.sheet = .newSubject }
                }
            }
        }
        // Как «Новая папка» в Заметках: создание раздела — внизу сайдбара, создание лекции — в списке.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                if case .subject(let name) = library.scope,
                   let subject = library.subjects.first(where: { $0.name == name }) {
                    Button("Экзамены", systemImage: "graduationcap") { examSubject = subject }
                        .buttonStyle(.borderless)
                        .padding(.horizontal, Spacing.l)
                }
                Button("Новый предмет", systemImage: "plus.circle") { library.sheet = .newSubject }
                    .buttonStyle(.borderless)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.l)
                    .padding(.vertical, Spacing.s)
                    .help("Новый предмет (⇧⌘N)")
            }
        }
        // Открытая лекция другого предмета закрывается: справа не остаётся лекции, которой нет в списке.
        .onChange(of: library.scope) {
            if case .subject(let name) = library.scope, let lecture = library.selectedLecture, lecture.meta.subject != name {
                library.selection = nil
            }
        }
        // Переименованный или удалённый предмет больше не выбран.
        .onChange(of: library.subjectNames) {
            if case .subject(let name) = library.scope, !library.subjectNames.contains(name) { library.scope = .all }
        }
    }

    @ViewBuilder
    private func subjectMenu(_ subject: SubjectRecord) -> some View {
        Button("Новая лекция…") { library.sheet = .newLecture(subject: subject.name) }
        Button("Экзамены…", systemImage: "graduationcap") { examSubject = subject }
        Button("Переименовать…") { library.sheet = .renameSubject(subject.name) }
        Button("Показать в Finder") { library.revealInFinder(subject.folder) }
        Divider()
        Button("Экспорт предмета в PDF") { subjectExport.export(subject, as: .pdf) }
            .disabled(subjectExport.run != nil)
        Button("Экспорт предмета в HTML") { subjectExport.export(subject, as: .html) }
            .disabled(subjectExport.run != nil)
        Divider()
        Button("Удалить…", role: .destructive) { library.requestDeleteSubject(subject.name) }
    }
}

extension CalendarDate {
    /// «14 октября 2026 г.»
    var formatted: String {
        date().formatted(.dateTime.day().month(.wide).year().locale(UIFormat.locale))
    }
}
