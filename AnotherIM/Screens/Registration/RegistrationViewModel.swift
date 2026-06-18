import another_xmpp
import Foundation
import SwiftUI

@MainActor
final class RegistrationViewModel: ObservableObject, @unchecked Sendable {
    @Published var username = ""

    private let appEnv: AppEnvironment

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }
}

// @MainActor
// final class RegistrationViewModel: ObservableObject, @unchecked Sendable {
//     @Published var selectedServer: RegistrationServer?
//     @Published var customServer = ""
//     @Published var username = ""
//     @Published var password = ""
//     @Published var confirmPassword = ""
//     @Published var captcha = ""
//     @Published var customServerError: String?
//     @Published var usernameError: String?
//     @Published var passwordError: String?
//     @Published var confirmPasswordError: String?
//     @Published var captchaError: String?
//     @Published var errorText: String?
//     @Published var certificatePrompt: CertificateApprovalPrompt?
//     @Published private(set) var captchaState: RegistrationCaptchaState?
//     @Published private(set) var isLoading = false
//
//     let availableServers: [RegistrationServer]
//
//     private let appEnv: AppEnvironment
//     private var activeClient: XMPPClientProto?
//     private var approvedCerts: [ApprovedCertificate] = []
//     private var eventTask: Task<Void, Never>?
//     private var pendingCertificateChallenge: ClientCertificateTrustChallenge?
//     private var isFinished = false
//
//     var isManualServer: Bool {
//         selectedServer == .manual
//     }
//
//     var isInputValid: Bool {
//         let serverOK = !serverHost.isEmpty && customServerError == nil
//         let usernameOK = !username.isEmpty && usernameError == nil
//         let passwordOK = !password.isEmpty && passwordError == nil
//         let confirmOK = !confirmPassword.isEmpty && confirmPasswordError == nil
//         return serverOK && usernameOK && passwordOK && confirmOK
//     }
//
//     init(appEnv: AppEnvironment) {
//         self.appEnv = appEnv
//         availableServers = [.anotherIM, .conversationsIM, .manual]
//         selectedServer = .anotherIM
//     }
//
//     func register() async {
//         await startRegistration(keepingCaptchaError: false, keepingApprovedCerts: false)
//     }
//
//     func submit() async {
//         if captchaState == nil {
//             await register()
//         } else {
//             await submitCaptcha()
//         }
//     }
//
//     func submitCaptcha() async {
//         guard let captchaState, let activeClient else { return }
//         let trimmedCaptcha = captcha.trimmingCharacters(in: .whitespacesAndNewlines)
//         guard !trimmedCaptcha.isEmpty else {
//             captchaError = L10n.Registration.Captcha.error
//             return
//         }
//
//         captchaError = nil
//         isLoading = true
//         var values = captchaState.values
//         values[captchaState.fieldName] = trimmedCaptcha
//         values["username"] = username.trimmingCharacters(in: .whitespacesAndNewlines)
//         values["password"] = password
//         await activeClient.dispatch(.registration(.submit(.init(singleValues: values))))
//     }
//
//     func reloadCaptcha() async {
//         guard captchaState != nil else { return }
//         captcha = ""
//         await startRegistration(keepingCaptchaError: true, keepingApprovedCerts: true)
//     }
//
//     func approveCertificate() async {
//         guard let challenge = pendingCertificateChallenge else { return }
//         approvedCerts.append(ApprovedCertificate(challenge))
//         pendingCertificateChallenge = nil
//         certificatePrompt = nil
//         await activeClient?.dispatch(
//             .security(.approveTemporaryCertificate(challengeId: challenge.id))
//         )
//     }
//
//     func rejectCertificate() async {
//         guard let challenge = pendingCertificateChallenge else { return }
//         pendingCertificateChallenge = nil
//         certificatePrompt = nil
//         await activeClient?.dispatch(
//             .security(.rejectCertificate(challengeId: challenge.id))
//         )
//         await fail(.certificateRejected)
//     }
//
//     func cancel() async {
//         isFinished = true
//         eventTask?.cancel()
//         eventTask = nil
//         await activeClient?.dispatch(.disconnect)
//         activeClient = nil
//         pendingCertificateChallenge = nil
//         certificatePrompt = nil
//         isLoading = false
//     }
//
//     func validateCustomServer() {
//         guard !customServer.isEmpty else {
//             customServerError = nil
//             return
//         }
//         customServerError = Self.validateCustomServer(customServer)
//     }
//
//     func validateUsername() {
//         guard !username.isEmpty else {
//             usernameError = nil
//             return
//         }
//         usernameError = Self.validateUsername(username)
//     }
//
//     func validatePassword() {
//         guard !password.isEmpty else {
//             passwordError = nil
//             return
//         }
//         passwordError = Self.validatePassword(password)
//         validateConfirmPassword()
//     }
//
//     func validateConfirmPassword() {
//         guard !confirmPassword.isEmpty else {
//             confirmPasswordError = nil
//             return
//         }
//         confirmPasswordError =
//             password == confirmPassword ? nil : L10n.Registration.ConfirmPassword.error
//     }
// }
//
// private extension RegistrationViewModel {
//     var serverHost: String {
//         if isManualServer {
//             return customServer.trimmingCharacters(in: .whitespacesAndNewlines)
//         }
//         return selectedServer?.domain ?? ""
//     }
//
//     func startRegistration(keepingCaptchaError: Bool, keepingApprovedCerts: Bool) async {
//         let savedCaptchaError = captchaError
//         let savedApprovedCerts = approvedCerts
//
//         validateCustomServer()
//         validateUsername()
//         validatePassword()
//         validateConfirmPassword()
//
//         guard isInputValid else { return }
//         guard let bareJid = makeBareJid() else {
//             errorText = L10n.Registration.Error.notAvailable
//             return
//         }
//
//         let previousClient = activeClient
//         eventTask?.cancel()
//         eventTask = nil
//         activeClient = nil
//         await previousClient?.dispatch(.disconnect)
//
//         resetTransientState()
//         if keepingCaptchaError {
//             captchaError = savedCaptchaError
//         }
//         if keepingApprovedCerts {
//             approvedCerts = savedApprovedCerts
//         }
//         isLoading = true
//
//         do {
//             let client = try appEnv.bootstrapClientFactory.makeRegistrationClient(
//                 bareJid: bareJid,
//                 password: password
//             )
//             activeClient = client
//             startEventLoop(client: client, bareJid: bareJid)
//             await client.dispatch(.connect)
//         } catch {
//             await fail(.notAvailable)
//         }
//     }
//
//     func startEventLoop(client: XMPPClientProto, bareJid: BareJID) {
//         eventTask?.cancel()
//         eventTask = Task { [weak self] in
//             await Self.observe(
//                 client: client,
//                 showCaptcha: { captchaState in
//                     await self?.showCaptcha(captchaState)
//                 },
//                 complete: {
//                     await self?.complete(bareJid: bareJid)
//                 },
//                 fail: { failure in
//                     await self?.fail(failure)
//                 },
//                 captchaRejected: {
//                     await self?.captchaRejected()
//                 },
//                 requestCertificateApproval: { challenge in
//                     await self?.requestCertificateApproval(challenge)
//                 },
//                 certificateDecisionApplied: { challengeId, approved in
//                     await self?.certificateDecisionApplied(challengeId: challengeId, approved: approved)
//                 }
//             )
//         }
//     }
//
//     nonisolated static func observe(
//         client: XMPPClientProto,
//         showCaptcha: @escaping @MainActor (RegistrationCaptchaState) async -> Void,
//         complete: @escaping @MainActor () async -> Void,
//         fail: @escaping @MainActor (RegistrationFlowFailure) async -> Void,
//         captchaRejected: @escaping @MainActor () async -> Void,
//         requestCertificateApproval:
//         @escaping @MainActor (ClientCertificateTrustChallenge) async -> Void,
//         certificateDecisionApplied: @escaping @MainActor (String, Bool) async -> Void
//     ) async {
//         let events = await client.events
//
//         for await event in events {
//             if Task.isCancelled {
//                 return
//             }
//
//             switch event {
//             case .connection(.online):
//                 await client.dispatch(.disconnect)
//                 await complete()
//                 return
//
//             case .connection(.failed(let reason)):
//                 await client.dispatch(.disconnect)
//                 await fail(RegistrationFlowFailure(reason: reason))
//                 return
//
//             case .connection(.disconnected(let reason)):
//                 await fail(RegistrationFlowFailure(reason: reason))
//                 return
//
//             case .registration(.challengeReceived(let challenge)):
//                 await showCaptcha(RegistrationCaptchaState(challenge: challenge))
//
//             case .registration(.succeeded):
//                 await client.dispatch(.disconnect)
//                 await complete()
//                 return
//
//             case .registration(.failed(let reason)):
//                 await client.dispatch(.disconnect)
//                 if reason.lowercased().contains("captcha") {
//                     await captchaRejected()
//                 } else {
//                     await fail(RegistrationFlowFailure(reason: reason))
//                 }
//                 return
//
//             case .security(.certificateTrustApprovalRequested(let challenge)):
//                 await requestCertificateApproval(challenge)
//
//             case .security(.certificateTrustDecisionApplied(let challengeId, let approved)):
//                 await certificateDecisionApplied(challengeId, approved)
//
//             case .security(.certificateTrustDecisionFailed):
//                 await client.dispatch(.disconnect)
//                 await fail(.certificateApprovalFailed)
//                 return
//
//             default:
//                 break
//             }
//         }
//
//         await fail(.streamClosed)
//     }
//
//     func showCaptcha(_ captchaState: RegistrationCaptchaState) {
//         self.captchaState = captchaState
//         captcha = ""
//         isLoading = false
//     }
//
//     func complete(bareJid: BareJID) async {
//         guard !isFinished else { return }
//         isFinished = true
//         eventTask = nil
//         activeClient = nil
//         pendingCertificateChallenge = nil
//         certificatePrompt = nil
//
//         do {
//             guard case .unlocked(let runtime) = appEnv.runtime else {
//                 throw RegistrationFlowFailure.notAvailable
//             }
//             _ = try await runtime.saveAccountAndStartClient(
//                 bareJid: bareJid,
//                 password: password,
//                 approvedCerts: approvedCerts
//             )
//             await appEnv.refreshAppState()
//             isLoading = false
//         } catch let failure as RegistrationFlowFailure {
//             errorText = failure.localizedText
//             isLoading = false
//         } catch {
//             errorText = RegistrationFlowFailure.unknown.localizedText
//             isLoading = false
//         }
//     }
//
//     func fail(_ failure: RegistrationFlowFailure) async {
//         guard !isFinished else { return }
//         isFinished = true
//         eventTask = nil
//         await activeClient?.dispatch(.disconnect)
//         activeClient = nil
//         pendingCertificateChallenge = nil
//         certificatePrompt = nil
//         password = ""
//         confirmPassword = ""
//         captcha = ""
//         captchaState = nil
//         errorText = failure.localizedText
//         isLoading = false
//     }
//
//     func captchaRejected() async {
//         guard !isFinished else { return }
//         eventTask = nil
//         activeClient = nil
//         captchaError = L10n.Registration.Captcha.error
//         captcha = ""
//         await startRegistration(keepingCaptchaError: true, keepingApprovedCerts: true)
//     }
//
//     func requestCertificateApproval(_ challenge: ClientCertificateTrustChallenge) {
//         pendingCertificateChallenge = challenge
//         certificatePrompt = CertificateApprovalPrompt(challenge)
//     }
//
//     func certificateDecisionApplied(challengeId: String, approved: Bool) async {
//         guard challengeId == pendingCertificateChallenge?.id else { return }
//         pendingCertificateChallenge = nil
//         if !approved {
//             await fail(.certificateRejected)
//         }
//     }
//
//     func resetTransientState() {
//         eventTask?.cancel()
//         eventTask = nil
//         isFinished = false
//         errorText = nil
//         certificatePrompt = nil
//         pendingCertificateChallenge = nil
//         approvedCerts.removeAll()
//         captchaState = nil
//         captcha = ""
//         captchaError = nil
//     }
//
//     func makeBareJid() -> BareJID? {
//         let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
//         guard !serverHost.contains("@"), !trimmedUsername.contains("@") else { return nil }
//         guard !serverHost.isEmpty, !trimmedUsername.isEmpty else { return nil }
//         let bareJid = try? BareJID("\(trimmedUsername)@\(serverHost)")
//         guard bareJid?.localpart != nil else { return nil }
//         return bareJid
//     }
//
//     static func validateCustomServer(_ server: String) -> String? {
//         let trimmedServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
//         let pattern =
//             #"^(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}(?::\d{1,5})?$"#
//         guard trimmedServer.range(of: pattern, options: .regularExpression) != nil else {
//             return L10n.Registration.ManualServer.Error.invalid
//         }
//         return nil
//     }
//
//     static func validateUsername(_ username: String) -> String? {
//         let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
//         guard trimmedUsername.wholeMatch(of: /[A-Za-z0-9._-]+/) != nil else {
//             return L10n.Registration.Username.Error.symbols
//         }
//         return nil
//     }
//
//     static func validatePassword(_ password: String) -> String? {
//         var errors: [String] = []
//
//         if password.count < 8 {
//             errors.append(L10n.Registration.Password.Error.Validation.characters)
//         }
//         if password.range(of: #"\d"#, options: .regularExpression) == nil {
//             errors.append(L10n.Registration.Password.Error.Validation.number)
//         }
//         if password.range(of: #"[A-Z]"#, options: .regularExpression) == nil {
//             errors.append(L10n.Registration.Password.Error.Validation.uppercase)
//         }
//         if password.range(of: #"[a-z]"#, options: .regularExpression) == nil {
//             errors.append(L10n.Registration.Password.Error.Validation.lowercase)
//         }
//         if password.range(of: #"[^\w\s]"#, options: .regularExpression) == nil {
//             errors.append(L10n.Registration.Password.Error.Validation.specialChar)
//         }
//
//         guard !errors.isEmpty else { return nil }
//         errors.insert(L10n.Registration.Password.Error.Validation.title, at: 0)
//         return errors.joined()
//     }
// }
//
// struct RegistrationServer: Identifiable, Equatable, Hashable, UniversalInputSelectionElement {
//     let id: String
//     let domain: String
//     let text: String?
//     let icon: Image? = nil
//
//     static func == (left: RegistrationServer, right: RegistrationServer) -> Bool {
//         left.id == right.id
//     }
//
//     func hash(into hasher: inout Hasher) {
//         hasher.combine(id)
//     }
//
//     static let anotherIM = RegistrationServer(
//         id: "another.im",
//         domain: "another.im",
//         text: "another.im"
//     )
//     static let conversationsIM = RegistrationServer(
//         id: "conversations.im",
//         domain: "conversations.im",
//         text: "conversations.im"
//     )
//     static let manual = RegistrationServer(
//         id: "manual",
//         domain: "",
//         text: L10n.Registration.Server.manual
//     )
// }
//
// struct RegistrationCaptchaState: Equatable {
//     let values: [String: String]
//     let fieldName: String
//     let imageData: Data?
//     let imageURL: URL?
//     let fallbackURL: URL?
//
//     init(
//         values: [String: String],
//         fieldName: String,
//         imageData: Data?,
//         imageURL: URL?,
//         fallbackURL: URL?
//     ) {
//         self.values = values
//         self.fieldName = fieldName
//         self.imageData = imageData
//         self.imageURL = imageURL
//         self.fallbackURL = fallbackURL
//     }
//
//     init(challenge: RegistrationChallenge) {
//         var values: [String: String] = [:]
//
//         for field in challenge.dataForm?.fields ?? [] {
//             guard let variable = field.variable else { continue }
//             values[variable] = field.values.first ?? field.options.first?.value ?? ""
//         }
//         for field in challenge.legacyFields {
//             values[field.name] = field.value ?? values[field.name] ?? ""
//         }
//
//         let captchaField = Self.captchaFieldName(challenge: challenge)
//         let imageData = Self.imageData(challenge: challenge)
//         let imageURL = Self.imageURL(challenge: challenge)
//         let fallbackURL = Self.fallbackURL(challenge: challenge)
//
//         self.init(
//             values: values,
//             fieldName: captchaField,
//             imageData: imageData,
//             imageURL: imageURL,
//             fallbackURL: fallbackURL
//         )
//     }
//
//     private static func captchaFieldName(challenge: RegistrationChallenge) -> String {
//         let visibleFields = challenge.dataForm?.fields.filter(shouldShowDataFormField) ?? []
//
//         if
//             let field = visibleFields.first(where: { field in
//                 field.media.flatMap(\.uris).contains { $0.type.hasPrefix("image/") }
//             })?.variable
//         {
//             return field
//         }
//
//         if
//             let field = visibleFields.first(where: { field in
//                 let variable = field.variable?.lowercased() ?? ""
//                 return variable.contains("captcha") || variable.contains("ocr")
//             })?.variable
//         {
//             return field
//         }
//
//         if let field = visibleFields.first(where: \.required)?.variable {
//             return field
//         }
//
//         if
//             let field = challenge.legacyFields.first(where: { field in
//                 let name = field.name.lowercased()
//                 return name.contains("captcha") || name.contains("ocr")
//             })?.name
//         {
//             return field
//         }
//
//         return "ocr"
//     }
//
//     private static func imageData(challenge: RegistrationChallenge) -> Data? {
//         for field in challenge.dataForm?.fields ?? [] {
//             for uri in field.media.flatMap(\.uris)
//                 where uri.type.hasPrefix("image/") && uri.uri.lowercased().hasPrefix("cid:")
//             {
//                 if let data = challenge.bitsOfBinaryData(forURI: uri.uri)?.data {
//                     return data
//                 }
//             }
//         }
//         return nil
//     }
//
//     private static func imageURL(challenge: RegistrationChallenge) -> URL? {
//         for field in challenge.dataForm?.fields ?? [] {
//             for uri in field.media.flatMap(\.uris) where uri.type.hasPrefix("image/") {
//                 let value = uri.uri.lowercased()
//                 if value.hasPrefix("http://") || value.hasPrefix("https://") {
//                     return URL(string: uri.uri)
//                 }
//             }
//         }
//         return nil
//     }
//
//     private static func fallbackURL(challenge: RegistrationChallenge) -> URL? {
//         if let fallbackURL = challenge.fallbackURL, let url = URL(string: fallbackURL) {
//             return url
//         }
//
//         return challenge.dataForm?.fields
//             .first { $0.variable == "captcha-fallback-url" }
//             .flatMap { $0.values.first }
//             .flatMap { URL(string: $0) }
//     }
//
//     private static func shouldShowDataFormField(_ field: DataFormField) -> Bool {
//         guard let variable = field.variable else { return false }
//         guard field.effectiveType != .fixed, field.effectiveType != .hidden else { return false }
//         return variable != "username" && variable != "password" && variable != "captcha-fallback-url"
//     }
// }
//
// private enum RegistrationFlowFailure: Error, Equatable {
//     case notAvailable
//     case usernameTaken
//     case tooManyRequests
//     case certificateRejected
//     case certificateApprovalFailed
//     case connectionFailed
//     case streamClosed
//     case unknown
//
//     var localizedText: String {
//         switch self {
//         case .notAvailable:
//             L10n.Registration.Error.notAvailable
//
//         case .usernameTaken:
//             L10n.Registration.Username.Error.inUse
//
//         case .tooManyRequests:
//             L10n.Registration.Error.tooManyRequests
//
//         case .certificateRejected:
//             L10n.Auth.Error.certificateRejected
//
//         case .certificateApprovalFailed:
//             L10n.Auth.Error.certificateApprovalFailed
//
//         case .connectionFailed:
//             L10n.Auth.Error.connectionFailed
//
//         case .streamClosed:
//             L10n.Auth.Error.streamClosed
//
//         case .unknown:
//             L10n.Registration.Error.unknown
//         }
//     }
//
//     init(reason: String) {
//         let reason = reason.lowercased()
//
//         if reason.contains("conflict") || reason.contains("userexists") || reason.contains("already") {
//             self = .usernameTaken
//         } else if
//             reason.contains("policy-violation") || reason.contains("too-many")
//             || reason.contains("resource-constraint")
//         {
//             self = .tooManyRequests
//         } else if
//             reason.contains("registration")
//             && (reason.contains("not") || reason.contains("unsupported"))
//         {
//             self = .notAvailable
//         } else if reason.contains("certificate rejected") {
//             self = .certificateRejected
//         } else if reason.contains("connectionunavailable") || reason.contains("connection unavailable") {
//             self = .connectionFailed
//         } else {
//             self = .unknown
//         }
//     }
// }
