import Foundation

private final class ImageSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let serverTrust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        completionHandler(serverTrust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }
}

enum MailImages {
    private static let maxBytes = 768 * 1024
    private static let hostPattern = #"^(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$"#

    static func load(_ addresses: [String]) async -> [String] {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 12
        config.timeoutIntervalForRequest = 8
        config.httpMaximumConnectionsPerHost = 4
        let session = URLSession(configuration: config, delegate: ImageSessionDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        return await withTaskGroup(of: (Int,String).self) { group in
            var result = Array(repeating: "", count: addresses.count)
            for (index, address) in addresses.enumerated() {
                group.addTask { (index, await fetch(address, session: session)) }
            }
            for await (index, data) in group { result[index] = data }
            return result
        }
    }

    private static func fetch(_ address: String, session: URLSession) async -> String {
        guard address.utf8.count <= 6000, let url = URL(string: address),
              url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host,
              host.range(of: hostPattern, options: .regularExpression) != nil,
              ![".local", ".localhost", ".internal", ".lan", ".home.arpa"].contains(where: { host.lowercased().hasSuffix($0) }),
              host.lowercased() != "localhost" else { return "" }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("image/png,image/jpeg,image/gif,image/webp", forHTTPHeaderField: "Accept")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let response = response as? HTTPURLResponse, response.statusCode == 200,
                  response.expectedContentLength <= maxBytes, let type = response.mimeType?.lowercased(),
                  ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(type) else {
                bytes.task.cancel()
                return ""
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < maxBytes else {
                    bytes.task.cancel()
                    return ""
                }
                data.append(byte)
            }
            guard matches(data, type: type) else { return "" }
            return "data:\(type);base64," + data.base64EncodedString()
        } catch { return "" }
    }

    private static func matches(_ data: Data, type: String) -> Bool {
        switch type {
        case "image/png": return data.starts(with: [137,80,78,71,13,10,26,10])
        case "image/jpeg": return data.starts(with: [255,216,255])
        case "image/gif": return data.starts(with: "GIF87a".utf8) || data.starts(with: "GIF89a".utf8)
        case "image/webp": return data.starts(with: "RIFF".utf8) && data.dropFirst(8).starts(with: "WEBP".utf8)
        default: return false
        }
    }
}
