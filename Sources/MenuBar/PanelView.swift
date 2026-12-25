import Core
import SwiftUI

/// The floating panel. The way out (Stop, Don’t, Close or Dismiss) is always in the top right corner, which never moves.
/// Buttons that let something happen are always further down, so a click meant for Stop can't land on one.
struct PanelView: View {
    @Bindable var model: PanelModel
    let settings: SettingsModel
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.showing {
            case .nothing: EmptyView()
            case .status: status
            case .question(.confirm(let question)): confirmation(question)
            case .question(.ask(let question)): openQuestion(question)
            case .typedRequest: typedRequest
            }
        }
        .padding(Look.padding)
        .frame(width: Look.width, alignment: .leading)
        .foregroundStyle(Color.paper)
        // The panel is never the active window, but its buttons work all the same.
        .environment(\.appearsActive, true)
    }

    private var quiet: Color { .paper.opacity(contrast == .increased ? 0.95 : 0.7) }

    private func top(_ light: Light.Kind, @ViewBuilder text: () -> some View, @ViewBuilder wayOut: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Light(kind: light, voice: model.voice)
            VStack(alignment: .leading, spacing: 2, content: text)
                .frame(maxWidth: .infinity, minHeight: Look.lightSize, alignment: .leading)
            wayOut().frame(height: Look.lightSize)
        }
    }

    /// Lines up with the text next to the light.
    private func below(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content).padding(.leading, Look.lightSize + 12)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 14, weight: .semibold)).lineLimit(8).fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(quiet).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func heard(size: CGFloat = 13, isMain: Bool = false) -> some View {
        if !model.heard.isEmpty {
            Text(model.heard)
                .font(Look.spoken(size))
                .foregroundStyle(isMain ? Color.paper : quiet)
                // Short while it works, because the panel lies over the top of a window.
                .lineLimit(isListening ? 5 : isMain ? 2 : 1)
                .truncationMode(isListening ? .head : .tail)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("You said: \(model.heard)")
        }
    }

    // MARK: Status

    private var isListening: Bool { if case .listening = model.status { true } else { false } }

    /// An answer that is more than a line or two gets the full width.
    private var longAnswer: String? {
        let text = switch model.status { case .done(let text), .answer(let text): text; default: "" }
        return text.count > 90 || text.contains("\n") ? text : nil
    }

    @ViewBuilder private var status: some View {
        top(.status(model.status)) {
            if isListening {
                heard(size: 19, isMain: true)
                if model.heard.isEmpty { title(model.status.title) } else { note(model.status.title) }
            } else if longAnswer != nil {
                if model.heard.isEmpty { title("Done") } else { heard(size: 15, isMain: true) }
            } else {
                heard()
                title(model.status.title)
            }
            if let caption { note(caption) }
        } wayOut: {
            if model.canStop {
                WayOut("Stop", showsKey: true, action: model.stop)
            } else {
                switch model.status {
                case .problem: WayOut("Dismiss", showsKey: false, action: model.dismissMessage)
                case .done, .answer: WayOut("Close", showsKey: false, action: model.dismissMessage)
                default: EmptyView()
                }
            }
        }
        if let longAnswer { below { scrollsIfLong(Text(longAnswer).font(.system(size: 14)).lineSpacing(3)) } }
    }

    private var caption: String? {
        if isListening, model.heard.isEmpty { return "Let go of \(settings.settings.holdKey.plainName) when you’re done" }
        return model.caption
    }

    private func scrollsIfLong(_ text: some View) -> some View {
        let text = text.frame(maxWidth: .infinity, alignment: .leading)
        return ViewThatFits(in: .vertical) {
            text
            VStack(alignment: .leading, spacing: 6) {
                ScrollView { text }
                note("Scroll to read all of it")
            }
        }
        .frame(maxHeight: 220)
    }

    // MARK: Questions

    @ViewBuilder private func confirmation(_ question: Confirmation) -> some View {
        top(.question) {
            heard()
            title(question.title)
        } wayOut: {
            WayOut("Don’t", showsKey: model.status.isBusy, action: model.decline)
        }
        below {
            scrollsIfLong(Text(question.detail).font(.system(size: 13)).lineSpacing(2))
                .padding(.leading, 12)
                // Marks what will be sent or done, like a quote in a message.
                .overlay(alignment: .leading) { Capsule().fill(Color.paper.opacity(0.35)).frame(width: 3) }
            Button(question.confirmLabel, action: model.agree).buttonStyle(PanelButton(isBright: true))
        }
    }

    @ViewBuilder private func openQuestion(_ question: String) -> some View {
        top(.question) {
            heard()
            title(question)
        } wayOut: {
            WayOut("Stop", showsKey: true, action: model.stop)
        }
        below {
            HStack(spacing: 8) {
                field(question, placeholder: model.hasKeyboard ? "Your answer" : "Click here to answer", cancel: model.stop)
                submitButton("Answer")
            }
            note("The AI is asking. Don’t type passwords or codes.")
        }
    }

    // MARK: Typed request

    @ViewBuilder private var typedRequest: some View {
        top(.typing) {
            field("Your request", placeholder: model.hasKeyboard ? "What should I do?" : "Click here to type", cancel: model.closeTypedRequest)
        } wayOut: {
            WayOut("Close", showsKey: model.hasKeyboard, action: model.closeTypedRequest)
        }
        below {
            HStack {
                note("Or hold \(settings.settings.holdKey.plainName) and speak")
                Spacer()
                submitButton("Run")
            }
        }
    }

    private func field(_ label: String, placeholder: String, cancel: @escaping () -> Void) -> some View {
        LineField(label: label, placeholder: placeholder, text: $model.draft, submit: model.submit, cancel: cancel)
            .padding(.horizontal, 11)
            .frame(height: 36)
            .background(Color.paper.opacity(0.1), in: .rect(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(Color.paper.opacity(model.hasKeyboard ? 0.75 : 0.25), lineWidth: model.hasKeyboard ? 1.5 : 1)
            }
    }

    private func submitButton(_ title: String) -> some View {
        Button(title, action: model.submit)
            .buttonStyle(PanelButton(isBright: true))
            .disabled(model.draft.allSatisfy(\.isWhitespace))
    }
}

/// The button that stops or says no, with the key that does the same.
private struct WayOut: View {
    let title: String
    let showsKey: Bool
    let action: () -> Void

    init(_ title: String, showsKey: Bool, action: @escaping () -> Void) {
        (self.title, self.showsKey, self.action) = (title, showsKey, action)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Text(title)
                if showsKey {
                    Text("esc")
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.paper.opacity(0.5)) }
                        .opacity(0.8)
                }
            }
        }
        .buttonStyle(PanelButton())
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityHint(showsKey ? "The Escape key does the same" : "")
    }
}
