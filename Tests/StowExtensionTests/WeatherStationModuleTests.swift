import Foundation
import StowExtensionSDK
import StowExtensions
import Testing

/// Answers for the synthetic station the way ESPHome's web server does.
private final class SyntheticStation: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var temperature = 1.76
    nonisolated(unsafe) static var isUp = true

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "weather-station.local" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let answers = [
            "/sensor/Outside Temperature": #"{"state": "\#(Self.temperature) °C", "value": \#(Self.temperature)}"#,
            "/sensor/Outside Humidity": #"{"state": "61 %", "value": 61}"#,
            "/sensor/Wind Speed": #"{"state": "12 km/h", "value": 12.4}"#,
        ]
        let answer = Self.isUp ? answers[url.path(percentEncoded: false)] : nil
        let response = HTTPURLResponse(
            url: url, statusCode: answer == nil ? 404 : 200, httpVersion: nil, headerFields: nil)
        if let response { client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
        client?.urlProtocol(self, didLoad: Data((answer ?? "").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// The module docs/modules.md builds, run as the guide says it runs.
@Suite(.serialized) struct WeatherStationModuleTests {
    private let host = ModuleHost(modules: [WeatherStationModule()])
    private let id = "org.example.weather-station"

    @Test func itShowsReadingsAndKeepsThemWhenTheStationStopsAnswering() async throws {
        URLProtocol.registerClass(SyntheticStation.self)
        defer { URLProtocol.unregisterClass(SyntheticStation.self) }
        var request = ModuleRequest(instanceID: UUID(), revision: 1)
        #expect(try host.render(request, moduleID: id).get().cards.isEmpty)

        SyntheticStation.isUp = true
        request.data = try await host.refresh(request, moduleID: id, enabled: true).outcome.get().data
        var cards = try host.render(request, moduleID: id).get().cards
        #expect(cards.map(\.title) == ["1.76 °C", "61 %", "12 km/h"])
        #expect(cards.map(\.status?.headline) == ["Cold out", nil, nil])

        request.configuration = .object(["coldBelow": .number(-5)])
        cards = try host.render(request, moduleID: id).get().cards
        #expect(cards.first?.status == nil, "The setting moves the warning")

        SyntheticStation.isUp = false
        request.revision = 2
        let failed = await host.refresh(request, moduleID: id, enabled: true).outcome
        #expect(failed == .failure(.failed("The station didn't answer for Outside Temperature.")))
        request.configuration = .object([:])
        request.isStale = true
        cards = try host.render(request, moduleID: id).get().cards
        #expect(cards.count == 3)
        #expect(cards.allSatisfy { $0.isStale && $0.status == nil }, "Old readings warn of nothing")
    }

    @Test func theGuideAndTheSiteShowThisModule() throws {
        let repository = URL(filePath: #filePath).appending(path: "../../..").standardizedFileURL
        func text(_ path: String) throws -> String {
            try String(contentsOf: repository.appending(path: path), encoding: .utf8)
        }
        let source = try text("Tests/StowExtensionTests/WeatherStationModule.swift")
        #expect(try text("docs/modules.md").contains("```swift\n\(source)```"))
        let escaped = [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;")].reduce(source) { text, pair in
            text.replacingOccurrences(of: pair.0, with: pair.1)
        }
        #expect(try text("site/modules.html").contains(escaped.trimmingCharacters(in: .newlines)))
    }
}
