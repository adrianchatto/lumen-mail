import Foundation

struct MailProblem: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

protocol MailWire: AnyObject {
    func secure() throws
    func write(_ data: Data) async throws
    func line() async throws -> String
    func take(_ length: Int) async throws -> Data
    func close()
}

extension MailWire {
    func say(_ line: String) async throws {
        guard !line.contains("\r") && !line.contains("\n") else { throw MailProblem("Invalid mail command.") }
        try await write(Data((line + "\r\n").utf8))
    }
}

/// A single, serial protocol exchange. URLSession performs certificate and hostname validation.
final class StreamWire: MailWire {
    private let session: URLSession
    private let task: URLSessionStreamTask
    private var buffer = Data()
    private var eof = false
    private var tls = false
    private let timeout: TimeInterval
    init(smtp: Bool, timeout: TimeInterval = 30) {
        self.timeout = timeout
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = 120
        session = URLSession(configuration:config)
        task = session.streamTask(withHostName:smtp ? "smtp.mail.me.com" : "imap.mail.me.com",port:smtp ? 587 : 993)
        task.resume()
    }
    func secure() throws {
        guard !tls, buffer.isEmpty else { throw MailProblem("Unexpected data during TLS negotiation.") }
        task.startSecureConnection()
        tls = true
    }
    func close() { task.cancel(); session.invalidateAndCancel() }
    func write(_ data: Data) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void,Error>) in
            task.write(data,timeout:timeout) { error in
                if let error { continuation.resume(throwing:error) }
                else { continuation.resume() }
            }
        }
    }
    private func receive() async throws {
        try Task.checkCancellation()
        guard !eof else { throw MailProblem("iCloud closed the connection.") }
        let (data,end): (Data,Bool) = try await withCheckedThrowingContinuation { continuation in
            task.readData(ofMinLength:1,maxLength:65536,timeout:timeout) { data,end,error in
                if let error { continuation.resume(throwing:error) }
                else { continuation.resume(returning:(data ?? Data(),end)) }
            }
        }
        eof = end
        guard !data.isEmpty else { throw MailProblem("No response from iCloud. Check the connection.") }
        buffer.append(data)
    }
    func line() async throws -> String {
        var start = buffer.startIndex
        while true {
            if let stop = buffer[start...].firstIndex(of:10) {
                let text = String(decoding:buffer[..<stop],as:UTF8.self)
                buffer.removeSubrange(...stop)
                return text.hasSuffix("\r") ? String(text.dropLast()) : text
            }
            guard buffer.count < 12*1024*1024 else { throw MailProblem("Server response too large.") }
            start = buffer.endIndex
            try await receive()
        }
    }
    func take(_ length: Int) async throws -> Data {
        guard (0...35_000_000).contains(length) else { throw MailProblem("Open this large attachment at iCloud.com.") }
        while buffer.count < length { try await receive() }
        let data = Data(buffer.prefix(length))
        buffer.removeFirst(length)
        return data
    }
}

final class SMTP {
    let wire: MailWire
    init(_ wire:MailWire) { self.wire = wire }
    @discardableResult func expect(_ codes: [Int]) async throws -> String {
        var result = ""
        for _ in 0..<60 {
            let line = try await wire.line()
            guard let code = Int(line.prefix(3)), codes.contains(code) else {
                throw MailProblem(line.hasPrefix("535") ? "Sign-in failed. Check the app-specific password." : "iCloud declined the outgoing message. Check recipients, account and attachment size.")
            }
            result += String(line.dropFirst(4))+"\n"
            if !line.dropFirst(3).hasPrefix("-") { return result }
        }
        throw MailProblem("Unexpected SMTP response.")
    }
    func negotiate() async throws -> String {
        try await expect([220])
        try await wire.say("EHLO [127.0.0.1]")
        let offered = try await expect([250])
        guard offered.uppercased().split(separator:"\n").contains("STARTTLS") else { throw MailProblem("Secure sending is unavailable.") }
        try await wire.say("STARTTLS")
        try await expect([220])
        try wire.secure()
        try await wire.say("EHLO [127.0.0.1]")
        return try await expect([250])
    }
}

func imapGreeting(_ wire:MailWire) async throws {
    try wire.secure()
    let hello = try await wire.line()
    guard hello.uppercased().hasPrefix("* OK") else { throw MailProblem("iCloud Mail is temporarily unavailable.") }
}
