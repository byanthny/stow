import Foundation
import StowExtensionSDK
import StowExtensions
import StowSampleExtension
import Testing

/// Records any request made through the URL loading system while registered.
private final class NetworkRecorder: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requests: [URL] = []
    override class func canInit(with request: URLRequest) -> Bool {
        requests.append(request.url ?? URL(fileURLWithPath: "/"))
        return false
    }
}

@Suite(.serialized) struct SyntheticModuleTests {
    private func request(_ configuration: JSONValue) -> ModuleRequest {
        ModuleRequest(instanceID: UUID(), revision: 1, configuration: configuration)
    }

    @Test func itShowsAsManyCardsAsItsSettingAsks() async throws {
        let module = SyntheticModule()
        #expect(try await module.render(request(.object([:]))).cards.count == 3)
        #expect(try await module.render(request(.object(["itemCount": .number(5)]))).cards.map(\.id).last == "sample-5")
        #expect(try await module.render(request(.object(["itemCount": .number(500)]))).cards.count == 20)
        #expect(try await module.render(request(.object(["itemCount": .number(-1)]))).cards.isEmpty)
        #expect(try await module.render(request(.object(["itemCount": .number(1e300)]))).cards.count == 20)
        #expect(try await module.render(request(.object(["itemCount": .number(-1e300)]))).cards.isEmpty)
        #expect(try await module.render(request(.object(["itemCount": .string("many")]))).cards.count == 3)
    }

    @Test func theHostAcceptsItsCards() async {
        let host = ModuleHost(modules: [SyntheticModule()])
        let outcome = await host.refresh(
            request(.object(["itemCount": .number(4)])), moduleID: SyntheticModule.id, enabled: true)
        guard case .success(let result) = outcome else {
            Issue.record("The sample module's result passes the host's checks")
            return
        }
        #expect(result.board.cards.count == 4)
        #expect(await host.refresh(request(.null), moduleID: SyntheticModule.id, enabled: false) == .failure(.disabled))
    }

    @Test func itMakesNoNetworkRequest() async throws {
        NetworkRecorder.requests = []
        URLProtocol.registerClass(NetworkRecorder.self)
        defer { URLProtocol.unregisterClass(NetworkRecorder.self) }
        _ = try await SyntheticModule().refresh(request(.object(["itemCount": .number(20)])))
        #expect(NetworkRecorder.requests.isEmpty)
    }
}
