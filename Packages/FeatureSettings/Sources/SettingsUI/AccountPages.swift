import AnotherComponents
import AnotherDesign
import AnotherFormat
import AnotherModels
import SwiftUI

/// A code another device of ours signs in with, no password typed there;
/// the two devices' keys come out verified for each other. Asked once per
/// visit: the code stays good on the server until used or expired.
struct LinkDeviceView: View {
    let jid: String
    let client: AccountsClient
    @State private var link: String?
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                if let link {
                    QRCodeView(link)
                        .frame(maxWidth: 260)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("Sign-in code", bundle: .module))
                    ShareLink(item: link) { Label { Text("Share Link", bundle: .module) } icon: { Image(systemName: "square.and.arrow.up") } }
                } else if let problem {
                    Text(verbatim: problem).foregroundStyle(.negative)
                } else {
                    HStack { ProgressView(); Text("Asking the server for a code…", bundle: .module) }
                }
            } footer: {
                Text("On the new device choose Sign in from another device and scan this code. Anyone with the code can sign in as you: show it only to your own device.", bundle: .module)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Link a Device", bundle: .module))
        .task {
            do { link = try await client.linkDevice(jid) } catch { problem = error.localizedDescription }
        }
    }
}

/// Where the account is signed in: the clients the server lists, connected
/// ones first, else the devices online now.
/// ponytail: a list to read, as anotherim-js has it; ending a session (`clients revoke`) waits.
struct SessionsView: View {
    let jid: String
    let client: AccountsClient
    @State private var sessions: [AccountSession]?

    var body: some View {
        List {
            if let sessions {
                ForEach(sessions.sorted { $0.connected && !$1.connected }) { session in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(verbatim: session.name).font(.listTitle)
                            if session.connected { Tag(Text("Online", bundle: .module), style: .tinted(.positive)) }
                        }
                        if let seen = session.lastSeen, !session.connected {
                            Text("Last seen \(TimeText().lastSeen(seen))", bundle: .module).font(.footnote).foregroundStyle(.secondary)
                        }
                        if !session.address.isEmpty {
                            Text(verbatim: session.address).font(.footnote.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(Text("Sessions", bundle: .module))
        .task { sessions = await client.sessions(jid) }
    }
}

/// Every field of our vCard a person sets, and who may read it; the picture
/// and the name above are the account page's. Several emails or phones: one a line.
struct ProfileEditor: View {
    let jid: String
    let client: AccountsClient
    @State private var profile: Profile?
    @State private var saved: Profile?
    @State private var problem: String?
    @State private var isSaving = false

    var body: some View {
        Form {
            if let binding = Binding($profile) {
                Section {
                    field("Full Name", binding.fullName)
                    field("Pronouns", binding.pronouns)
                    TextField(text: binding.about, axis: .vertical) { Text("Bio", bundle: .module) }.lineLimit(2...6)
                }
                Section {
                    lines("Email", binding.emails)
                    lines("Phone", binding.phones)
                    field("Website", binding.website)
                }
                Section {
                    field("Organization", binding.organization)
                    field("Title", binding.title)
                    field("City", binding.locality)
                    field("Country", binding.country)
                    TextField(text: binding.birthday, prompt: Text(verbatim: "YYYY-MM-DD")) { Text("Birthday", bundle: .module) }
                }
                Section {
                    Picker(selection: binding.visibility) {
                        Text("Contacts", bundle: .module).tag(Profile.Visibility.contacts)
                        Text("Name and Picture: Everyone", bundle: .module).tag(Profile.Visibility.basic)
                        Text("Everyone", bundle: .module).tag(Profile.Visibility.everyone)
                    } label: {
                        Text("Who Can See It", bundle: .module)
                    }
                } footer: {
                    if let problem {
                        Text(verbatim: problem).foregroundStyle(.negative)
                    } else if binding.wrappedValue.visibility == .basic {
                        Text("Anyone can see your name and picture; the rest only your contacts.", bundle: .module)
                    }
                }
            } else if let problem {
                Text(verbatim: problem).foregroundStyle(.negative)
            } else {
                ProgressView()
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Profile", bundle: .module))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(action: save) { Text("Save", bundle: .module) }
                    .disabled(profile == nil || profile == saved || isSaving)
                    .accessibilityIdentifier("settings.profile.save")
            }
        }
        .task {
            do {
                profile = try await client.profile(jid)
                saved = profile
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func field(_ title: LocalizedStringKey, _ text: Binding<String>) -> some View {
        TextField(text: text) { Text(title, bundle: .module) }.labeled(Text(title, bundle: .module))
    }

    private func lines(_ title: LocalizedStringKey, _ list: Binding<[String]>) -> some View {
        TextField(text: Binding(
            get: { list.wrappedValue.joined(separator: "\n") },
            set: { list.wrappedValue = $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
        ), axis: .vertical) { Text(title, bundle: .module) }
        .labeled(Text(title, bundle: .module))
    }

    private func save() {
        guard var profile else { return }
        profile.emails = profile.emails.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        profile.phones = profile.phones.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await client.saveProfile(jid, profile)
                self.profile = profile
                saved = profile
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

/// The gateways the account's server offers (Telegram, Matrix, SMS…): linked
/// or not; each opens its page.
struct GatewaysView: View {
    let jid: String
    let client: AccountsClient
    @State private var gateways: [Gateway]?

    var body: some View {
        List {
            if let gateways {
                if gateways.isEmpty {
                    Text("Your server offers no gateways to other networks.", bundle: .module).foregroundStyle(.secondary)
                }
                ForEach(gateways) { gateway in
                    NavigationLink { GatewayPage(jid: jid, gateway: gateway, client: client) } label: {
                        LabeledContent {
                            if gateway.linked { Tag(Text("Linked", bundle: .module), style: .tinted(.positive)) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(verbatim: gateway.name)
                                if gateway.name != gateway.jid {
                                    Text(verbatim: gateway.jid).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(Text("Other Networks", bundle: .module))
        .task { gateways = await client.gateways(jid) }
    }
}

/// Linking the account to one gateway: the service's words and form (a
/// phone number, a code, a QR code to scan with the other app), Link, then
/// its next form until it says done; once linked, Unlink.
struct GatewayPage: View {
    let jid: String
    let gateway: Gateway
    let client: AccountsClient
    @State private var step: GatewayStep?
    @State private var answers: [String: [String]] = [:]
    @State private var problem: String?
    @State private var isWorking = false
    @State private var confirmingUnlink = false

    var body: some View {
        Form {
            if let step {
                if step.linked {
                    Section {
                        Label { Text("Linked", bundle: .module) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.positive) }
                        Button(role: .destructive) { confirmingUnlink = true } label: { Text("Unlink", bundle: .module) }
                    } footer: {
                        Text("Unlinking removes its people from your contacts.", bundle: .module)
                    }
                } else {
                    if !step.instructions.isEmpty {
                        Section { Text(verbatim: step.instructions) }
                    }
                    if let form = step.form {
                        Section {
                            DataFormView(fields: form.fields, answers: $answers)
                        } footer: {
                            if !step.error.isEmpty { Text(verbatim: step.error).foregroundStyle(.negative) }
                        }
                    }
                }
            } else if problem == nil {
                ProgressView()
            }
            if let problem {
                Text(verbatim: problem).foregroundStyle(.negative)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text(verbatim: gateway.name))
        .disabled(isWorking)
        .toolbar {
            if let step, !step.linked, step.form != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: link) { Text("Link", bundle: .module) }
                        .accessibilityIdentifier("settings.gateway.link")
                }
            }
        }
        .confirmationDialog(Text("Unlink \(gateway.name)?", bundle: .module), isPresented: $confirmingUnlink, titleVisibility: .visible) {
            Button(role: .destructive, action: unlink) { Text("Unlink", bundle: .module) }
        }
        .task { await read() }
    }

    private func read() async {
        do {
            let next = try await client.gatewayStep(jid, gateway.jid)
            answers = Dictionary((next.form?.fields ?? []).map { ($0.variable, $0.values) }, uniquingKeysWith: { first, _ in first })
            step = next
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    private func link() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let next = try await client.linkGateway(jid, gateway.jid, answers)
                if let form = next.form { answers = Dictionary(form.fields.map { ($0.variable, $0.values) }, uniquingKeysWith: { first, _ in first }) }
                step = next.form == nil && next.error.isEmpty ? GatewayStep(linked: true) : next
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func unlink() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await client.unlinkGateway(jid, gateway.jid)
                await read()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

/// The account's stream as it goes, element by element (credentials redacted):
/// on while this page is open, off when it closes; what the session kept comes first.
struct ConsoleView: View {
    let jid: String
    let client: AccountsClient
    @State private var lines: [ConsoleLine] = []

    var body: some View {
        ScrollViewReader { proxy in
            List(lines) { line in
                VStack(alignment: .leading, spacing: 2) {
                    Label {
                        Text(line.date, format: .dateTime.hour().minute().second())
                    } icon: {
                        Image(systemName: line.outgoing ? "arrow.up.right" : "arrow.down.left")
                    }
                    .font(.caption2)
                    .foregroundStyle(line.outgoing ? AnyShapeStyle(.accent) : AnyShapeStyle(.secondary))
                    Text(verbatim: line.xml).font(.caption.monospaced()).textSelection(.enabled)
                }
                .id(line.id)
            }
            .onChange(of: lines.count) { if let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) } }
        }
        .navigationTitle(Text("XML Console", bundle: .module))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: lines.map { "\($0.outgoing ? ">>" : "<<") \($0.xml)" }.joined(separator: "\n\n")) {
                    Label { Text("Share", bundle: .module) } icon: { Image(systemName: "square.and.arrow.up") }
                }
                .disabled(lines.isEmpty)
            }
        }
        .task {
            for await line in client.console(jid) {
                lines.append(line)
                // ponytail: the last 2000 elements; a long session wants paging.
                if lines.count > 2000 { lines.removeFirst(lines.count - 2000) }
            }
        }
    }
}
