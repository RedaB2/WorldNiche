import Foundation
import LinkPresentation
import UIKit

struct PassportLinkRecord: Decodable, Sendable, Identifiable {
    let id: UUID
    let token: String?
    let expiresAt: String
    let countries: [String]
    let design: PassportDesign
    let palette: StudioPalette
    let format: StudioFormat
    var expiration: Date? {
        (try? Date(expiresAt, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ??
            (try? Date(expiresAt, strategy: .iso8601))
    }
}

extension SocialAPI {
    func createPassport(owner: UUID, snapshot: PassportSnapshot) async throws -> PassportLinkRecord {
        guard currentUserID() == owner, snapshot.selection != nil else { throw SocialError.rejected }
        return try await linkRPC("create_passport_link", body: [
            "p_owner": owner.uuidString, "p_countries": snapshot.countries, "p_design": snapshot.design.rawValue,
            "p_palette": snapshot.palette.rawValue, "p_format": snapshot.format.rawValue
        ])
    }

    func passportLinks(owner: UUID) async throws -> [PassportLinkRecord] {
        guard currentUserID() == owner else { throw CancellationError() }
        return try await linkRPC("my_passport_links", body: ["p_owner": owner.uuidString])
    }

    func revokePassport(owner: UUID, id: UUID) async throws {
        guard currentUserID() == owner else { throw CancellationError() }
        let removed: Bool = try await linkRPC("revoke_passport_link", body: ["p_owner": owner.uuidString, "p_id": id.uuidString])
        guard removed else { throw SocialError.invalidResponse }
    }

    private func linkRPC<Response: Decodable & Sendable>(_ name: String, body: [String: Any]) async throws -> Response {
        #if DEBUG && targetEnvironment(simulator)
        // Optional isolated database harness. No authorization header or social session is forwarded.
        if await SocialUITestFixture.isActive, PassportEndpoint.loopback {
            var request = URLRequest(url: PassportEndpoint.origin.appending(path: "rpc/\(name)"))
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let data = try await PassportEndpoint.fetch(request, limit: 16384)
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            return try decoder.decode(Response.self, from: data)
        }
        #endif
        return try await rpc(name, body: body)
    }
}

enum PassportEndpoint {
    #if DEBUG && targetEnvironment(simulator)
    static let loopback = ProcessInfo.processInfo.arguments.contains("-worldniche-loopback-passport") &&
        ProcessInfo.processInfo.arguments.contains("-worldniche-journal-fixture")
    #endif

    static var origin: URL {
        #if DEBUG && targetEnvironment(simulator)
        if loopback { return URL(string: "http://127.0.0.1:17681")! }
        #endif
        return URL(string: "https://worldniche.app")!
    }

    static func read(_ token: String) async throws -> PassportSnapshot {
        guard PassportRoute.valid(token) else { throw URLError(.fileDoesNotExist) }
        let data = try await fetch(URLRequest(url: origin.appending(path: "p-data/\(token)")), limit: 2048)
        let card = try JSONDecoder().decode(PassportSnapshot.self, from: data)
        guard card.selection != nil else { throw SocialError.invalidResponse }
        return card
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func fetch(_ request: URLRequest, limit: Int) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw SocialError.invalidResponse }
        if http.statusCode == 404 { throw URLError(.fileDoesNotExist) }
        guard http.statusCode == 200, http.expectedContentLength <= limit else { throw SocialError.unavailable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw SocialError.invalidResponse }
            data.append(byte)
        }
        return data
    }
}

@MainActor struct VerifiedPassport {
    let record: PassportLinkRecord
    let url: URL
    let image: UIImage
    let metadata: LPLinkMetadata

    static func load(_ record: PassportLinkRecord, expected: PassportSnapshot) async throws -> VerifiedPassport {
        guard let token = record.token, PassportRoute.valid(token),
              record.design == expected.design, record.palette == expected.palette, record.format == expected.format,
              record.countries == expected.countries, let proof = expected.print,
              let expiry = record.expiration, expiry > Date() else { throw SocialError.invalidResponse }
        let site = PassportEndpoint.origin
        let url = site.appending(path: "p/\(token)")
        var landing = URLRequest(url: url)
        landing.httpMethod = "HEAD"
        _ = try await PassportEndpoint.fetch(landing, limit: 1_000_000)
        let remote = try await PassportEndpoint.read(token)
        guard remote == expected else { throw SocialError.invalidResponse }
        let request = URLRequest(url: site.appending(path: "p-og/\(token).png"))
        let png = try await PassportEndpoint.fetch(request, limit: 2_000_000)
        guard let image = UIImage(data: png), image.size == CGSize(width: 1200, height: 630) else {
            throw SocialError.invalidResponse
        }
        let metadata = LPLinkMetadata()
        metadata.originalURL = url
        metadata.url = url
        metadata.title = "Passport · " + proof.summary
        metadata.imageProvider = NSItemProvider(object: image)
        return VerifiedPassport(record: record, url: url, image: image, metadata: metadata)
    }
}
