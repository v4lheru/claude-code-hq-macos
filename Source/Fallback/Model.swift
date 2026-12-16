import Combine
import Foundation

// Input contract: written by hud-hook, one JSON object on stdin.
// Every string is display text; the panel answers with indices, never labels.

struct OptionInput: Decodable {
    let label: String
    let description: String?
}

struct QuestionInput: Decodable {
    let header: String?
    let question: String
    let multiSelect: Bool?
    let caution: Bool?
    let command: String?
    let options: [OptionInput]

    var isMulti: Bool { multiSelect ?? false }
    var isCaution: Bool { caution ?? false }
}

struct PermissionInput: Decodable {
    let tool: String
    let summary: String?
    let detailLabel: String?
    let detail: String
}

struct HUDInput: Decodable {
    let nonce: String?
    let project: String?
    let session: String?
    let agent: String?
    let kind: String
    let questions: [QuestionInput]?
    let permission: PermissionInput?

    static let maxOptions = 4

    var isValid: Bool {
        switch kind {
        case "questions":
            guard let questions, !questions.isEmpty else { return false }
            return questions.allSatisfy { (1...HUDInput.maxOptions).contains($0.options.count) }
        case "permission":
            return permission != nil
        default:
            return false
        }
    }
}

enum HUDResult: String {
    case answered
    case allow
    case deny
    case dismissed
    case openEditor = "open_editor"
}

enum KeyCode {
    static let escape: UInt16 = 53
    static let returnKey: UInt16 = 36
    static let enter: UInt16 = 76
}

final class HUDModel: ObservableObject {
    let input: HUDInput
    @Published var step = 0
    @Published var selections: [Set<Int>]
    @Published var others: [String]
    @Published var pointer: CGPoint?
    var onFinish: (HUDResult) -> Void = { _ in }

    init(input: HUDInput) {
        self.input = input
        let count = input.questions?.count ?? 0
        selections = Array(repeating: [], count: count)
        others = Array(repeating: "", count: count)
    }

    var isPermission: Bool { input.kind == "permission" }
    var questions: [QuestionInput] { input.questions ?? [] }
    var question: QuestionInput { questions[step] }
    var isLastStep: Bool { step >= questions.count - 1 }
    var trimmedOther: String { others[step].trimmingCharacters(in: .whitespacesAndNewlines) }
    var canFinishStep: Bool { !selections[step].isEmpty || !trimmedOther.isEmpty }

    /// Keys never answer a caution question or a permission prompt: those need a click.
    var keysEnabled: Bool { !isPermission && !question.isCaution }

    func choose(_ index: Int) {
        guard !isPermission, question.options.indices.contains(index) else { return }
        if question.isMulti {
            selections[step].formSymmetricDifference([index])
            return
        }
        selections[step] = [index]
        others[step] = ""
        advance()
    }

    func submitOther() {
        guard !isPermission, !trimmedOther.isEmpty else { return }
        if !question.isMulti { selections[step] = [] }
        advance()
    }

    func done() {
        guard !isPermission, question.isMulti, canFinishStep else { return }
        advance()
    }

    func back() {
        guard step > 0 else { return }
        step -= 1
    }

    func finish(_ result: HUDResult) {
        onFinish(result)
    }

    private func advance() {
        if isLastStep {
            finish(.answered)
        } else {
            step += 1
        }
    }

    /// Returns true when the key was consumed.
    func handleKey(code: UInt16, characters: String, command: Bool, editingText: Bool) -> Bool {
        if code == KeyCode.escape {
            finish(.dismissed)
            return true
        }
        if command && characters.lowercased() == "o" {
            finish(.openEditor)
            return true
        }
        let isReturn = code == KeyCode.returnKey || code == KeyCode.enter
        if editingText {
            guard isReturn else { return false }
            if keysEnabled { question.isMulti ? done() : submitOther() }
            return true
        }
        guard keysEnabled, !command else { return false }
        if isReturn {
            done()
            return true
        }
        if let digit = Int(characters), (1...question.options.count).contains(digit) {
            choose(digit - 1)
            return true
        }
        return false
    }

    func answersPayload() -> [[String: Any]] {
        questions.indices.map { index in
            let other = others[index].trimmingCharacters(in: .whitespacesAndNewlines)
            return [
                "selected": selections[index].sorted(),
                "other": other.isEmpty ? NSNull() : other,
            ]
        }
    }
}
