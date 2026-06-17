import another_xmpp
import Foundation

struct CertificateApprovalPrompt: Equatable, Identifiable {
    let id: String
    let domain: String
    let port: Int
    let securityMode: ClientCertificateTrustChallenge.SecurityMode
    let fingerprintSHA256: String
    let problems: [String]
    let subjectSummary: String?
    let issuerSummary: String?
    let notBefore: Date?
    let notAfter: Date?

    init(_ challenge: ClientCertificateTrustChallenge) {
        id = challenge.id
        domain = challenge.domain.rawValue
        port = challenge.port
        securityMode = challenge.securityMode
        fingerprintSHA256 = challenge.fingerprintSHA256
        problems = challenge.problems
        subjectSummary = challenge.subjectSummary
        issuerSummary = challenge.issuerSummary
        notBefore = challenge.notBefore
        notAfter = challenge.notAfter
    }
}

struct ApprovedCertificate: Equatable {
    let domain: String
    let port: Int
    let securityMode: Int
    let fingerprintSHA256: String

    init(_ challenge: ClientCertificateTrustChallenge) {
        domain = challenge.domain.rawValue
        port = challenge.port
        securityMode = challenge.securityMode.rawValue
        fingerprintSHA256 = challenge.fingerprintSHA256
    }

    func matches(_ challenge: ClientCertificateTrustChallenge) -> Bool {
        domain == challenge.domain.rawValue
            && port == challenge.port
            && securityMode == challenge.securityMode.rawValue
            && fingerprintSHA256 == challenge.fingerprintSHA256
    }
}
