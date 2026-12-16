import AppKit
import Foundation

// hud: shows one question set or one permission prompt and prints the answer.
// Input: one JSON object on stdin (see Model.swift). Output: one JSON line.
// Exit 0 with a line on stdout, 2 on bad input or usage, 3 without a display.

enum ExitCode {
    static let usage: Int32 = 2
    static let noDisplay: Int32 = 3
}

struct Options {
    var snapshotPath: String?
    var appearance: String?
    var quiet = false
    var autoselect: String?
    var preselect: [Int] = []
    var step = 0
    var inputPath: String?

    static let usage = """
        usage: hud [--quiet] [--appearance dark|light] [--input <json>]
                   [--snapshot <png> [--preselect 0,2] [--step N]]
                   [--test-autoselect first|last|allow|deny|dismiss|open|other:<text>]
        Reads the panel input as JSON on stdin unless --input is given.
        """

    static func parse(_ arguments: [String]) -> Options? {
        var options = Options()
        var rest = arguments.dropFirst()
        func value() -> String? { rest.isEmpty ? nil : rest.removeFirst() }
        while let flag = value() {
            switch flag {
            case "--quiet": options.quiet = true
            case "--snapshot":
                guard let path = value() else { return nil }
                options.snapshotPath = path
            case "--appearance":
                guard let name = value(), ["dark", "light"].contains(name) else { return nil }
                options.appearance = name
            case "--input":
                guard let path = value() else { return nil }
                options.inputPath = path
            case "--preselect":
                guard let list = value() else { return nil }
                options.preselect = list.split(separator: ",").compactMap { Int($0) }
            case "--step":
                guard let text = value(), let step = Int(text) else { return nil }
                options.step = step
            case "--test-autoselect":
                if let next = rest.first, !next.hasPrefix("--") {
                    options.autoselect = value()
                } else {
                    options.autoselect = "first"
                }
            default:
                return nil
            }
        }
        return options
    }
}

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func readInput(_ options: Options) -> HUDInput {
    let data: Data
    if let path = options.inputPath {
        guard let contents = FileManager.default.contents(atPath: path) else {
            fail("hud: cannot read \(path)", code: ExitCode.usage)
        }
        data = contents
    } else {
        data = FileHandle.standardInput.readDataToEndOfFile()
    }
    guard let input = try? JSONDecoder().decode(HUDInput.self, from: data), input.isValid else {
        fail("hud: input is not a valid panel request", code: ExitCode.usage)
    }
    return input
}

func emit(_ result: HUDResult, model: HUDModel) {
    var object: [String: Any] = ["action": result.rawValue]
    if let nonce = model.input.nonce { object["nonce"] = nonce }
    if result == .answered { object["answers"] = model.answersPayload() }
    guard var line = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
        exit(1)
    }
    line.append(0x0A)
    FileHandle.standardOutput.write(line)
}

/// Drives the model the way clicks would, for unattended tests.
func autoselectSteps(mode: String, model: HUDModel) -> [() -> Void] {
    switch mode {
    case "dismiss": return [{ model.finish(.dismissed) }]
    case "open": return [{ model.finish(.openEditor) }]
    case "allow": return [{ model.finish(model.isPermission ? .allow : .dismissed) }]
    case "deny": return [{ model.finish(model.isPermission ? .deny : .dismissed) }]
    default: break
    }
    if model.isPermission { return [{ model.finish(.deny) }] }
    let typed = mode.hasPrefix("other:") ? String(mode.dropFirst("other:".count)) : nil
    var steps: [() -> Void] = []
    for question in model.questions {
        if let typed {
            steps.append {
                if question.isMulti { model.choose(0) }
                model.others[model.step] = typed
                question.isMulti ? model.done() : model.submitOther()
            }
        } else if question.isMulti {
            steps.append { model.choose(0) }
            steps.append { model.choose(1) }
            steps.append { model.done() }
        } else {
            let index = mode == "last" ? question.options.count - 1 : 0
            steps.append { model.choose(index) }
        }
    }
    return steps
}

guard let options = Options.parse(CommandLine.arguments) else {
    fail(Options.usage, code: ExitCode.usage)
}
let model = HUDModel(input: readInput(options))
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

if let snapshotPath = options.snapshotPath {
    if !model.isPermission {
        model.step = min(max(0, options.step), model.questions.count - 1)
        model.selections[model.step] = Set(options.preselect.filter(model.question.options.indices.contains))
    }
    let dark = options.appearance.map { $0 == "dark" }
        ?? (app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    exit(Snapshot.render(model: model, dark: dark, to: snapshotPath) ? 0 : 1)
}

guard CGSessionCopyCurrentDictionary() != nil, !NSScreen.screens.isEmpty else {
    fail("hud: no window server session", code: ExitCode.noDisplay)
}

let executable = Bundle.main.executableURL?.resolvingSymlinksInPath()
    ?? URL(fileURLWithPath: CommandLine.arguments[0])
let controller = PanelController(
    model: model,
    appearance: options.appearance.map { NSAppearance(named: $0 == "dark" ? .darkAqua : .aqua) } ?? nil,
    runDirectory: executable.deletingLastPathComponent().appendingPathComponent("run").path)

var finished = false
model.onFinish = { result in
    guard !finished else { return }
    finished = true
    if result == .openEditor && ProcessInfo.processInfo.environment["HUD_NO_OPEN"] == nil {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-a", "Visual Studio Code"]
        try? open.run()
    }
    emit(result, model: model)
    controller.close(code: 0)
}

// The hook is terminated when the editor answers first: leave without a word.
var signalSources: [DispatchSourceSignal] = []
for number in [SIGTERM, SIGINT, SIGHUP] {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        finished = true
        controller.close(code: 0)
    }
    source.resume()
    signalSources.append(source)
}

controller.show(playSound: !options.quiet)

if let mode = options.autoselect {
    let steps = autoselectSteps(mode: mode, model: model)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
        FileHandle.standardError.write(Data((controller.statusLine + "\n").utf8))
    }
    for (index, step) in steps.enumerated() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8 + 0.12 * Double(index), execute: step)
    }
}

app.run()
