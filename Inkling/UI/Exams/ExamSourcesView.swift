import SwiftUI

struct ExamSourcesView: View {
    let subject: SubjectRecord
    let question: Exam.Question
    @Environment(LiteratureCenter.self) private var literature
    @Environment(KonspektSearchCenter.self) private var search
    @Environment(AppSettings.self) private var settings
    @State private var passages: [LiteraturePassage]?
    @State private var expanded = false
    @State private var failed = false

    var body: some View {
        let topic = question.matchKey
        let hits = search.examMatches(topic, lectures: subject.lectures)
        let books = settings.literatureEnabled && settings.literatureSubjectCollections[subject.name] != nil
        return DisclosureGroup("Материалы · лекций \(hits.count), страниц \(passages?.count ?? 0)", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                if hits.isEmpty { Text("В доступных конспектах совпадений нет.").foregroundStyle(.secondary) }
                ForEach(hits, id: \.id) { hit in
                    Label(hit.topic, systemImage: "doc.text").font(.headline)
                    Text(verbatim: hit.text).textSelection(.enabled)
                }
                if !books {
                    Text("Чтобы искать в учебниках, подключите коллекцию предмета в настройках.").foregroundStyle(.secondary)
                } else if failed {
                    Text("Не удалось прочитать индекс учебников.")
                } else if let passages {
                    if passages.isEmpty { Text("В учебниках совпадений нет.").foregroundStyle(.secondary) }
                    ForEach(passages.indices, id: \.self) { i in
                        let passage = passages[i]
                        DisclosureGroup("\(passage.book) · стр. \(passage.page)") {
                            Text(verbatim: passage.text).textSelection(.enabled)
                        }
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: books ? settings.literatureSubjectCollections[subject.name] : nil) {
            passages = nil
            failed = false
            guard books else { return }
            do {
                let found = try await literature.examPassages(subject: subject.name, topic: topic)
                if !Task.isCancelled { passages = found }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
