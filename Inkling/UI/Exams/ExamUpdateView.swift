import SwiftUI

struct ExamUpdateView: View {
    @Environment(\.dismiss) private var dismiss
    @State var update: ExamUpdate
    let progress: ExamProgress
    let apply: (Exam) -> Void

    var body: some View {
        let used = Set(update.links.values)
        let removed = update.previous.questions.filter { !used.contains($0.id) }
        let retained = used.intersection(progress.ratings.keys).count
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Обновить программу").font(.title2.bold())
            Text("Сохранится оценок: \(retained) из \(progress.ratings.count) · Новых вопросов: \(update.incoming.count - used.count)")
            Text("Проверьте повторы. Свяжите одинаковые формулировки вручную или оставьте их новыми. Текущий билет завершится.")
                .foregroundStyle(.secondary)
            List {
                ForEach(update.incoming) { item in
                    VStack(alignment: .leading) {
                        Text(item.label)
                        Picker("Перенести оценку", selection: Binding<UUID?>(
                            get: { update.links[item.id] },
                            set: { update.links[item.id] = $0 }
                        )) {
                            Text("Новый вопрос").tag(nil as UUID?)
                            ForEach(update.previous.questions.filter {
                                $0.matchKey == item.matchKey && (!used.contains($0.id) || update.links[item.id] == $0.id)
                            }) { old in
                                Text("\(old.label) · \(progress.ratings[old.id]?.rawValue ?? "Без оценки")").tag(Optional(old.id))
                            }
                        }
                    }
                }
                if !removed.isEmpty {
                    Section("В архив вместе с прежними оценками") {
                        ForEach(removed) { item in Text(item.label).foregroundStyle(.secondary) }
                    }
                }
            }
            HStack {
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Применить изменения") { dismiss(); apply(update.merged()) }.buttonStyle(.borderedProminent)
            }
        }.padding(Spacing.l).frame(width: 660, height: 450)
    }
}

extension Exam.Question {
    var label: String { (ticket.map { "Билет №\($0) · " } ?? "") + text }
}
