import XCTest
@testable import Thockbox

/// Answers a download with a canned reply.
private final class StubDownload: URLProtocol {
    static var reply: Result<(status: Int, body: Data, statesSize: Bool), URLError> = .success((200, Data(), false))

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        switch Self.reply {
        case .success(let reply):
            let headers = reply.statesSize ? ["Content-Length": "\(reply.body.count)"] : nil
            let response = HTTPURLResponse(url: request.url!, statusCode: reply.status,
                                           httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.body)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

/// A download that never finishes: it states `statedSize` bytes if given,
/// sends the first `firstBytes`, and then nothing more until it's stopped.
private final class EndlessDownload: URLProtocol {
    static var statedSize: Int?
    static var firstBytes = 0

    /// Fulfilled once, when the download is stopped. It's set by the test
    /// and taken on the thread URLSession loads on, so both go through a
    /// lock, and it's taken before it's fulfilled: fulfilling lets the test
    /// go on to its next download, whose expectation a later "now it's
    /// nil" would have thrown away.
    private static let lock = NSLock()
    private static var waiting: XCTestExpectation?

    static func tell(_ expectation: XCTestExpectation) {
        lock.withLock { waiting = expectation }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func stopLoading() {
        let expectation = Self.lock.withLock { () -> XCTestExpectation? in
            defer { Self.waiting = nil }
            return Self.waiting
        }
        expectation?.fulfill()
    }

    override func startLoading() {
        // With its type, as GitHub sends it: without one the response is
        // held back until enough has come to guess the type from.
        var headers = ["Content-Type": "application/octet-stream"]
        headers["Content-Length"] = Self.statedSize.map { "\($0)" }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                       httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(count: Self.firstBytes))
    }
}

/// The update's download: kept when it's a plausible size, and given up on
/// when it's larger than any release could be.
final class UpdateDownloadTests: XCTestCase {
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("update.dmg") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("DownloadTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// What the download ended with: nil when it was kept.
    private func download(limit: Int64) async -> String? {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubDownload.self]
        do {
            try await Updater.download(URL(string: "https://example.com/ThockBox-1.2.0.dmg")!, to: file,
                                       limit: limit, session: URLSession(configuration: config))
            return nil
        } catch {
            return (error as? UpdateError)?.message ?? "\(error)"
        }
    }

    func testADownloadWithinTheLimitIsKept() async throws {
        let body = Data((0..<5000).map { UInt8($0 % 251) })
        StubDownload.reply = .success((200, body, true))
        let refusal = await download(limit: 5000)
        XCTAssertNil(refusal)
        XCTAssertEqual(try Data(contentsOf: file), body)
    }

    func testADownloadOverTheLimitIsRefused() async {
        for statesSize in [true, false] {
            StubDownload.reply = .success((200, Data(count: 5001), statesSize))
            let refusal = await download(limit: 5000)
            XCTAssertEqual(refusal, "The download is too large to be ThockBox.", "states its size: \(statesSize)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "nothing is kept")
        }
    }

    /// It's given up on while it's still arriving, not once all of it is
    /// here: that is what keeps a wrong file from filling the disk. By the
    /// size it states, or without one, by what has come so far.
    func testADownloadOverTheLimitIsGivenUpOnBeforeItHasArrived() async {
        for (statedSize, firstBytes) in [(1_000_000_000, 1000), (nil, 6000)] as [(Int?, Int)] {
            EndlessDownload.statedSize = statedSize
            EndlessDownload.firstBytes = firstBytes
            let stopped = expectation(description: "the download is stopped")
            EndlessDownload.tell(stopped)
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [EndlessDownload.self]
            let session = URLSession(configuration: config)
            let file = self.file
            let download = Task { () -> String? in
                do {
                    try await Updater.download(URL(string: "https://example.com/ThockBox-1.2.0.dmg")!, to: file,
                                               limit: 5000, session: session)
                    return nil
                } catch {
                    return (error as? UpdateError)?.message ?? "\(error)"
                }
            }
            await fulfillment(of: [stopped], timeout: 5)
            // Ends the download in a run where nothing gave up on it.
            session.invalidateAndCancel()
            let refusal = await download.value
            XCTAssertEqual(refusal, "The download is too large to be ThockBox.", "states its size: \(statedSize != nil)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "nothing is kept")
        }
    }

    func testAFailedDownloadSaysWhy() async {
        StubDownload.reply = .success((404, Data("Not Found".utf8), true))
        var refusal = await download(limit: 5000)
        XCTAssertEqual(refusal, "The download failed.")

        StubDownload.reply = .failure(URLError(.networkConnectionLost))
        refusal = await download(limit: 5000)
        XCTAssertEqual(refusal, "The download didn't finish. Check your connection, then try again.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
