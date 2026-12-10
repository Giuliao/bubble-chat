import Foundation

struct FeedValidators: Codable, Sendable {
    var etag: String?
    var modified: String?
}

enum FeedFetchResult: Sendable {
    case unchanged
    case updated(FeedDocument, FeedValidators)
}

/// A foreground app service: no credential store, cookies, cache, or background URLSession.
struct FeedFetcher: Sendable {
    private final class Redirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        // URLSession invokes delegate methods on its own serial queue.
        private var count = 0
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            count += 1
            guard count <= 5, let url = request.url, FeedAddress.parse(url.absoluteString) != nil,
                  !(response.url?.scheme == "https" && url.scheme != "https") else { completionHandler(nil); return }
            var next = request
            if response.url?.host != url.host || response.url?.scheme != url.scheme || response.url?.port != url.port {
                next.setValue(nil, forHTTPHeaderField: "If-None-Match")
                next.setValue(nil, forHTTPHeaderField: "If-Modified-Since")
            }
            completionHandler(next)
        }
    }

    func fetch(_ subscription: FeedSubscription, validators: FeedValidators) async throws -> FeedFetchResult {
        guard let url = FeedAddress.parse(subscription.url.absoluteString) else { throw FeedError.address }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20; config.timeoutIntervalForResource = 35
        config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: Redirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("application/rss+xml, application/atom+xml, application/xml, text/xml, */*;q=0.1", forHTTPHeaderField: "Accept")
        request.setValue(validators.etag, forHTTPHeaderField: "If-None-Match")
        request.setValue(validators.modified, forHTTPHeaderField: "If-Modified-Since")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw FeedError.response }
        if http.statusCode == 304 { return .unchanged }
        guard http.statusCode == 200 else { throw FeedError.response }
        guard http.expectedContentLength <= FeedParser.maxBytes else { throw FeedError.size }
        var data = Data()
        for try await byte in bytes {
            guard data.count < FeedParser.maxBytes else { throw FeedError.size }
            data.append(byte)
        }
        try Task.checkCancellation()
        let doc = try FeedParser.parse(data, subscription: subscription, baseURL: http.url ?? url)
        return .updated(doc, FeedValidators(etag: http.value(forHTTPHeaderField: "ETag"), modified: http.value(forHTTPHeaderField: "Last-Modified")))
    }
}
