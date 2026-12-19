import SwiftUI

struct ExamQuestionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var items: [Exam.Question]
    let original: String
    let apply: ([Exam.Question]) -> Void
    @State private var selection: UUID?
    @State private var showSource = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack {
                Text("Вопросов: \(items.count)").font(.headline)
                Spacer()
                if !original.isEmpty { Toggle("Исходный текст", isOn: $showSource).toggleStyle(.button) }
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Применить") { apply(items); dismiss() }
                    .disabled(items.isEmpty || items.contains { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                    .buttonStyle(.borderedProminent)
            }
            HStack {
                List(items, selection: $selection) { item in
                    Text(MathText.preview(item.label)).lineLimit(2)
                }.frame(width: 240)
                if showSource {
                    ScrollView { Text(verbatim: original).textSelection(.enabled) }.frame(maxWidth: .infinity)
                } else if let index = items.firstIndex(where: { $0.id == selection }) {
                    detail(index).id(items[index].id)
                } else {
                    ContentUnavailableView("Выберите вопрос", systemImage: "list.number")
                }
            }
            Button("Добавить вопрос", systemImage: "plus") {
                let item = Exam.Question(text: "")
                items.append(item)
                selection = item.id
                showSource = false
            }
        }
        .padding(Spacing.l)
        .frame(width: 700, height: 465)
        .onAppear { selection = items.first?.id }
    }

    private func detail(_ index: Int) -> some View {
        let id = items[index].id
        let last = index == items.count - 1
        return VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                Text("Вопрос \(index + 1)").font(.headline)
                Spacer()
                Button("Выше", systemImage: "arrow.up") { items.swapAt(index, index - 1) }.disabled(index == 0)
                Button("Ниже", systemImage: "arrow.down") { items.swapAt(index, index + 1) }.disabled(last)
                Button("Убрать", systemImage: "minus.circle") {
                    items.remove(at: index)
                    selection = items.indices.contains(index) ? items[index].id : items.last?.id
                }
            }
            TextField("Номер билета (необязательно)", text: Binding(get: {
                items.first { $0.id == id }?.ticket ?? ""
            }, set: { value in
                let number = value.trimmingCharacters(in: .whitespaces)
                if let i = items.firstIndex(where: { $0.id == id }) { items[i].ticket = number.isEmpty ? nil : number }
            }))
            TextEditor(text: Binding(get: { items.first { $0.id == id }?.text ?? "" }, set: { value in
                if let i = items.firstIndex(where: { $0.id == id }) { items[i].text = value }
            })).accessibilityLabel("Формулировка вопроса")
            if items[index].answer != nil {
                Text("При изменении формулировки проверьте готовый ответ.").foregroundStyle(.secondary)
                ScrollView { MathText(markdown: items[index].answer ?? "") }.frame(maxHeight: 100)
            } else {
                Button("Разделить по строкам") {
                    let parts = items[index].text.split(whereSeparator: \.isNewline).map { Exam.Question(text: String($0), ticket: items[index].ticket) }
                    guard parts.count > 1 else { return }
                    items.replaceSubrange(index...index, with: parts)
                    selection = parts.first?.id
                }.disabled(!items[index].text.contains(where: \.isNewline))
                Button("Объединить со следующим") {
                    let following = items.remove(at: index + 1)
                    items[index].text += "\n" + following.text
                }.disabled(last || items[index + 1].answer != nil || items[index].ticket != items[index + 1].ticket)
            }
        }
    }
}
