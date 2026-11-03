import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import SecurityCore
import SwiftUI

/// A room's (or our server's) CAPTCHA: who asks, its words, the form with
/// its picture, Send. A wrong answer says so; the room's own refusal, with
/// its Try Again, follows in the chat.
struct CaptchaPromptView: View {
    @State private var model: CaptchaPromptModel
    let onClose: () -> Void

    init(model: CaptchaPromptModel, onClose: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.onClose = onClose
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    Text("\(model.question.asker) asks you to prove you are a person before it lets you in.", bundle: .module)
                    if !model.question.text.isEmpty {
                        Text(verbatim: model.question.text).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    DataFormView(fields: model.question.form.fields, answers: $model.answers)
                        .disabled(model.isWorking || model.error != nil)
                } footer: {
                    if let error = model.error {
                        Text("The answer was not accepted: \(error)", bundle: .module).foregroundStyle(.negative)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(Text("Verification", bundle: .module))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Cancel", bundle: .module), action: onClose)
                        .accessibilityIdentifier("captcha.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await model.send() } } label: { Text("Send", bundle: .module) }
                        .disabled(!model.canSend)
                        .accessibilityIdentifier("captcha.send")
                }
            }
            .onChange(of: model.isDone) { if model.isDone { onClose() } }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }
}

public extension View {
    /// Ask each CAPTCHA the client brings, one at a time over this view.
    func captchaPrompt(_ client: SecurityClient) -> some View {
        modifier(CaptchaPrompt(client: client))
    }
}

private struct CaptchaPrompt: ViewModifier {
    let client: SecurityClient
    @State private var question: CaptchaQuestion?

    func body(content: Content) -> some View {
        content
            .task {
                for await next in client.captchas() { question = next }
            }
            .sheet(item: Binding(get: { question }, set: { if $0 == nil { close() } })) { question in
                CaptchaPromptView(model: CaptchaPromptModel(question: question, client: client), onClose: close)
            }
    }

    /// Closed: unanswered, the challenge is forgotten; the next, if any, follows.
    private func close() {
        guard let question else { return }
        self.question = nil
        Task { try? await client.answerCaptcha(question, nil) }
    }
}

#Preview {
    CaptchaPromptView(model: CaptchaPromptModel(question: Fixtures.captchaQuestion, client: .fixture()), onClose: {})
}
