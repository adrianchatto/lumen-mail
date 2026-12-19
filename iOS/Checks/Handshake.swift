import Foundation
@main struct Probe {
    static func main() async throws {
        let imap = StreamWire(smtp:false)
        defer { imap.close() }
        try await imapGreeting(imap)
        print("IMAP greeting over TLS passed")
        let smtp = StreamWire(smtp:true)
        defer { smtp.close() }
        let features = try await SMTP(smtp).negotiate()
        print("SMTP STARTTLS passed. Offers authenticated sending:",features.contains("AUTH"))
    }
}
