import Foundation

/// A JSON adapter for the offline integration test. Use the shipping codec and review state.
private struct Request: Decodable {
    let account: String
    let previous: DomainReview?
    let seed: [String: String]
    let messages: [Data]
    let action: String?
    let domain: String
}
private struct Result: Encodable {
    let state: DomainReview
    let uploads: [Data]
    let parsed: Int
    let status: String
}

@main struct DecisionExchange {
    static func main() throws {
        let request = try JSONDecoder().decode(Request.self, from: FileHandle.standardInput.readDataToEndOfFile())
        var review = request.previous ?? DomainReview()
        if request.previous == nil { review.decisions = request.seed }
        if let action = request.action { review.decide(request.domain, action) }
        let incoming = request.messages.compactMap { SenderDecision.parse($0, account: request.account) }
        let pending = review.merge(incoming)
        let result = Result(state: review, uploads: pending.map { $0.wire(account: request.account) },
                            parsed: incoming.count, status: review.status(sender: "sender@" + request.domain))
        FileHandle.standardOutput.write(try JSONEncoder().encode(result))
    }
}
