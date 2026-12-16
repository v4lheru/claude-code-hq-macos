import SwiftUI

enum Palette {
    static let accent = Color(red: 0.85, green: 0.46, blue: 0.33)
    static let caution = Color(red: 0.93, green: 0.58, blue: 0.14)
}

enum Metrics {
    static let panelWidth: CGFloat = 408
    static let panelRadius: CGFloat = 22
    static let cardRadius: CGFloat = 12
    static let codeMaxHeight: CGFloat = 138
    static let codeScrollThreshold = 8
    static let codeCharsPerLine = 50
}

let hudSpace = "hud"

// MARK: - Root

struct HUDView: View {
    @ObservedObject var model: HUDModel
    var snapshot = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HeaderBar(model: model)
            if let permission = model.input.permission, model.isPermission {
                PermissionBody(model: model, permission: permission, snapshot: snapshot)
            } else {
                QuestionBody(model: model, snapshot: snapshot)
            }
            FooterBar(model: model)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .frame(width: Metrics.panelWidth)
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .coordinateSpace(name: hudSpace)
    }
}

// MARK: - Header and footer

struct HeaderBar: View {
    @ObservedObject var model: HUDModel

    private var subtitle: String {
        [model.input.agent, model.input.session]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(
                    colors: [Palette.accent, Palette.accent.opacity(0.72)],
                    startPoint: .top, endPoint: .bottom))
                .frame(width: 20, height: 20)
                .overlay(Image(systemName: "sparkle")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white))
            Text(verbatim: model.input.project ?? "Claude Code")
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
            if !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if model.questions.count > 1 {
                Text(verbatim: "\(model.step + 1) / \(model.questions.count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
            Button { model.finish(.dismissed) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(HUDButtonStyle(model: model, kind: .round))
            .accessibilityLabel("Dismiss")
        }
    }
}

struct FooterBar: View {
    @ObservedObject var model: HUDModel

    private var hint: String {
        guard model.keysEnabled else { return "click to answer · esc dismisses" }
        return "click, then 1–\(model.question.options.count) · esc dismisses"
    }

    var body: some View {
        HStack(spacing: 6) {
            if !model.isPermission && model.step > 0 {
                Button { model.back() } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(HUDButtonStyle(model: model, kind: .ghost))
            }
            Button { model.finish(.openEditor) } label: {
                Label("Open in VS Code", systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(HUDButtonStyle(model: model, kind: .ghost))
            Spacer(minLength: 8)
            if !model.isPermission && model.question.isMulti {
                Button { model.done() } label: {
                    Text(model.isLastStep ? "Done" : "Next").frame(minWidth: 52)
                }
                .buttonStyle(HUDButtonStyle(model: model, kind: .primary))
                .disabled(!model.canFinishStep)
                .opacity(model.canFinishStep ? 1 : 0.45)
            } else {
                Text(verbatim: hint)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.leading, -8)
    }
}

// MARK: - Question

struct QuestionBody: View {
    @ObservedObject var model: HUDModel
    let snapshot: Bool

    var body: some View {
        let question = model.question
        VStack(alignment: .leading, spacing: 12) {
            TitleBlock(
                chip: question.header,
                tint: question.isCaution ? Palette.caution : Palette.accent,
                title: question.question,
                summary: nil)
            if let command = question.command, !command.isEmpty {
                CodeBlock(label: "This runs", icon: "exclamationmark.triangle.fill",
                          tint: Palette.caution, text: command, snapshot: snapshot)
            }
            VStack(spacing: 7) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                    Button { model.choose(index) } label: {
                        OptionLabel(
                            index: index, option: option,
                            selected: model.selections[model.step].contains(index),
                            multi: question.isMulti, showHint: model.keysEnabled)
                    }
                    .buttonStyle(HUDButtonStyle(
                        model: model,
                        kind: .card(selected: model.selections[model.step].contains(index))))
                }
                OtherField(model: model)
            }
        }
        .id(model.step)
    }
}

struct TitleBlock: View {
    let chip: String?
    let tint: Color
    let title: String
    let summary: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let chip, !chip.isEmpty {
                Text(verbatim: chip.uppercased())
                    .font(.system(size: 9.5, weight: .bold))
                    .kerning(0.6)
                    .foregroundStyle(tint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(tint.opacity(0.16)))
            }
            Text(verbatim: title)
                .font(.system(size: 15, weight: .semibold))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            if let summary, !summary.isEmpty {
                Text(verbatim: summary)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct OptionLabel: View {
    let index: Int
    let option: OptionInput
    let selected: Bool
    let multi: Bool
    let showHint: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            if showHint {
                Text(verbatim: "\(index + 1)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.09)))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: option.label)
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                if let description = option.description, !description.isEmpty {
                    Text(verbatim: description)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            if multi {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(selected ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.tertiary))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct OtherField: View {
    @ObservedObject var model: HUDModel

    private var text: Binding<String> {
        Binding(get: { model.others[model.step] }, set: { model.others[model.step] = $0 })
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "pencil")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 20)
            TextField("Other…", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
            if !model.question.isMulti && !model.trimmedOther.isEmpty {
                Button { model.submitOther() } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Palette.accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send answer")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

// MARK: - Permission

struct PermissionBody: View {
    @ObservedObject var model: HUDModel
    let permission: PermissionInput
    let snapshot: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TitleBlock(chip: "Permission", tint: Palette.caution,
                       title: "Allow \(permission.tool)?", summary: permission.summary)
            CodeBlock(label: permission.detailLabel ?? "Input", icon: "terminal",
                      tint: .secondary, text: permission.detail, snapshot: snapshot)
            HStack(spacing: 8) {
                Button { model.finish(.deny) } label: {
                    Text("Deny").frame(maxWidth: .infinity)
                }
                .buttonStyle(HUDButtonStyle(model: model, kind: .neutral))
                Button { model.finish(.allow) } label: {
                    Text("Allow").frame(maxWidth: .infinity)
                }
                .buttonStyle(HUDButtonStyle(model: model, kind: .primary))
            }
        }
    }
}

// MARK: - Shared pieces

struct CodeBlock: View {
    let label: String
    let icon: String
    let tint: Color
    let text: String
    let snapshot: Bool
    @Environment(\.colorScheme) private var scheme

    private var needsScroll: Bool {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let wrapped = lines.reduce(0) { $0 + max(1, ($1.count + Metrics.codeCharsPerLine - 1) / Metrics.codeCharsPerLine) }
        return wrapped > Metrics.codeScrollThreshold
    }

    private var code: some View {
        Text(verbatim: text)
            .font(.system(size: 11.5, design: .monospaced))
            .lineSpacing(2.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(verbatim: label.uppercased()).kerning(0.6)
            } icon: {
                Image(systemName: icon)
            }
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(tint)
            Group {
                if needsScroll {
                    ScrollView(.vertical) { code }
                        .frame(height: Metrics.codeMaxHeight)
                } else {
                    code
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(scheme == .dark ? Color.black.opacity(0.30) : Color.black.opacity(0.055)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

/// Hover comes from the model's pointer, which the hosting view feeds from an
/// always-active tracking area: SwiftUI's own hover is unreliable in a panel
/// that is neither key nor in the active app.
struct HUDButtonStyle: ButtonStyle {
    enum Kind: Equatable {
        case card(selected: Bool)
        case primary
        case neutral
        case ghost
        case round
    }

    @ObservedObject var model: HUDModel
    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        styled(configuration.label)
            .background(GeometryReader { proxy in
                let frame = proxy.frame(in: .named(hudSpace))
                let hover = model.pointer.map(frame.contains) ?? false
                background(hover: hover, pressed: configuration.isPressed)
            })
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    @ViewBuilder
    private func styled(_ label: Configuration.Label) -> some View {
        switch kind {
        case .card, .round:
            label
        case .primary:
            label.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 34)
        case .neutral:
            label.font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 14).frame(height: 34)
        case .ghost:
            label.font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 8).frame(height: 26)
        }
    }

    @ViewBuilder
    private func background(hover: Bool, pressed: Bool) -> some View {
        let lift = pressed ? 0.07 : (hover ? 0.045 : 0)
        switch kind {
        case .card(let selected):
            let shape = RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
            shape.fill(selected ? Palette.accent.opacity(0.18 + lift) : Color.primary.opacity(0.06 + lift))
                .overlay(shape.strokeBorder(
                    selected || hover ? Palette.accent.opacity(selected ? 0.75 : 0.5) : Color.primary.opacity(0.07),
                    lineWidth: 1))
        case .primary:
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Palette.accent)
                .brightness(pressed ? -0.08 : (hover ? 0.05 : 0))
        case .neutral:
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.09 + lift))
        case .ghost:
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(lift * 1.6))
        case .round:
            Circle().fill(Color.primary.opacity(0.08 + lift))
        }
    }
}
