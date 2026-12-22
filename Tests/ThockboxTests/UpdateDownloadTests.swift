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
