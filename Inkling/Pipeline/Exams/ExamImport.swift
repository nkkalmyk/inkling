import AppKit
import PDFKit
import Vision

struct ExamImport: Sendable {
    var text = ""
    var warnings: [String] = []

    enum Failure: LocalizedError {
        case unreadable(String)
        var errorDescription: String? {
            switch self {
            case .unreadable(let file): "Не удалось получить текст из «\(file)». Проверьте файл или вставьте текст вручную."
            }
        }
    }

    /// Некоторые PDF сопоставляют кириллическую «к» с латинской буквой kra.
    static func repairLayer(_ text: String) -> String {
        text.replacing(/([А-Яа-яЁё])ĸ/, with: { String($0.1) + "к" })
            .replacing(/ĸ(?=[А-Яа-яЁё])/, with: "к")
    }

    @concurrent
    static func load(_ files: [URL]) async throws -> ExamImport {
        var result = ExamImport()
        for file in files {
            try Task.checkCancellation()
            let access = file.startAccessingSecurityScopedResource()
            defer { if access { file.stopAccessingSecurityScopedResource() } }
            let name = file.lastPathComponent
            let text: String
            switch file.pathExtension.lowercased() {
            case "txt":
                var encoding = String.Encoding.utf8
                text = try String(contentsOf: file, usedEncoding: &encoding)
            case "docx":
                text = try NSAttributedString(url: file, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
                                              documentAttributes: nil).string
                result.warnings.append("Сверьте нумерацию, таблицы и формулы Word с оригиналом.")
            case "pdf":
                guard let pdf = PDFDocument(url: file), !pdf.isLocked else { throw Failure.unreadable(name) }
                var pages: [String] = []
                var missing: [String] = []
                var scanned = false
                for index in 0..<pdf.pageCount {
                    try Task.checkCancellation()
                    guard let page = pdf.page(at: index) else {
                        missing.append(String(index + 1))
                        continue
                    }
                    let layer = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let content: String
                    if layer.contains(where: \.isLetter) {
                        content = repairLayer(PageTextExtractor.orderedLayer(of: page) ?? layer)
                    } else {
                        scanned = true
                        content = PageTextExtractor.extract(page).text
                    }
                    if content.isEmpty { missing.append(String(index + 1)) }
                    else { pages.append(content) }
                }
                if !missing.isEmpty {
                    result.warnings.append("\(name) — нет текста на стр. " + missing.joined(separator: ", "))
                }
                if scanned { result.warnings.append("Сверьте распознанные страницы с PDF.") }
                text = pages.joined(separator: "\n")
            default:
                let image = try ImageProcessor.loadOriented(file)
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["ru-RU", "en-US"]
                let scaled = ImageProcessor.resized(image, maxDimension: PageTextExtractor.ocrLongSide)
                try VNImageRequestHandler(ciImage: scaled).perform([request])
                text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                result.warnings.append("Сверьте распознанный текст с фотографиями.")
            }
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { throw Failure.unreadable(name) }
            if !result.text.isEmpty { result.text += "\n" }
            result.text += clean
        }
        var seen = Set<String>()
        result.warnings = result.warnings.filter { seen.insert($0).inserted }
        return result
    }
}
