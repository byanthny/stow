import Foundation
import StowExtensionSDK
import StowExtensions
import Testing

/// A scripted module: each refresh waits for its gate when one is set, then answers as told.
private actor ScriptedModule: StowModule {
    enum Answer: Sendable {
        case board(ModuleBoard, identity: String?)
        case throwing(ModuleError)
        case hang
    }
    nonisolated let descriptor: AccessoryDescriptor
    nonisolated let manifest: ModuleManifest
    private var answer: Answer
    private(set) var calls: [ModuleRequest] = []
    private var gate: CheckedContinuation<Void, Never>?
    private var holds = false

    init(id: String = "org.stow.scripted", apiVersion: Int = 2, answer: Answer = .board(.init(), identity: nil)) {
        descriptor = AccessoryDescriptor(id: id, name: "Scripted", apiVersion: apiVersion, supportedSlots: [])
        manifest = ModuleManifest(
            enableTitle: "Show scripted items", sections: [ModuleSectionSpec(id: "inbox", title: "Inbox")])
        self.answer = answer
    }

    func set(_ answer: Answer) { self.answer = answer }
    func hold() { holds = true }
    func release() {
        holds = false
        gate?.resume()
        gate = nil
    }

    func refresh(_ request: ModuleRequest) async throws -> ModuleRefreshResult {
        calls.append(request)
        if holds { await withCheckedContinuation { gate = $0 } }
        switch answer {
        case .board(let board, let identity):
            return ModuleRefreshResult(
                revision: request.revision, state: request.state, identity: identity.map(ModuleIdentity.init),
                board: board)
        case .throwing(let error): throw error
        case .hang:
            try await Task.sleep(for: .seconds(30))
            throw CancellationError()
        }
    }

    func render(_ request: ModuleRequest) async throws -> ModuleBoard { .init() }
}

/// Waits up to five seconds for the module to have been called `count` times.
private func waitForCalls(_ module: ScriptedModule, _ count: Int) async throws {
    for _ in 0..<500 where await module.calls.count < count { try await Task.sleep(for: .milliseconds(10)) }
}

@Suite struct ModuleHostTests {
    private let instance = UUID()
    private func request(_ revision: UInt64, pins: [String] = [], expected: String? = nil) -> ModuleRequest {
        ModuleRequest(
            instanceID: instance, revision: revision, pins: pins.map { ModulePin(itemID: $0) },
            expectedIdentity: expected.map(ModuleIdentity.init))
    }
    private func card(_ id: String, section: String = "inbox", title: String = "Synthetic", link: String? = nil)
        -> ModuleCard
    {
        ModuleCard(id: id, sectionID: section, title: title, link: link)
    }

    @Test func onlyApiVersionTwoModulesRegister() {
        let registry = ModuleRegistry(modules: [
            ScriptedModule(id: "org.stow.one", apiVersion: 1), ScriptedModule(id: "org.stow.two"),
            ScriptedModule(id: "org.stow.two"), ScriptedModule(id: "org.stow.three", apiVersion: 3),
        ])
        #expect(registry.failures["org.stow.one"] == .unsupportedVersion)
        #expect(registry.failures["org.stow.three"] == .unsupportedVersion)
        #expect(registry.failures["org.stow.two"] == .invalidManifest, "A repeated ID registers neither")
        #expect(registry.manifests.isEmpty)
    }

    @Test func aDisabledModuleIsNeverCalled() async {
        let module = ScriptedModule()
        let host = ModuleHost(modules: [module])
        let outcome = await host.refresh(request(1), moduleID: module.descriptor.id, enabled: false)
        #expect(outcome == .failure(.disabled))
        #expect(await module.calls.isEmpty)
    }

    @Test func overlappingRefreshesJoinAndChangedInputsFollowUp() async throws {
        let module = ScriptedModule(answer: .board(ModuleBoard(cards: [card("a")]), identity: nil))
        await module.hold()
        let host = ModuleHost(modules: [module])
        let id = module.descriptor.id
        async let first = host.refresh(request(1), moduleID: id, enabled: true)
        try await waitForCalls(module, 1)
        async let joined = host.refresh(request(2), moduleID: id, enabled: true)
        async let followed = host.refresh(request(3, pins: ["a"]), moduleID: id, enabled: true)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await module.calls.count == 1, "Requests with the same inputs share one refresh")
        await module.release()
        let results = await [first, joined, followed]
        #expect(results.allSatisfy { if case .success = $0 { true } else { false } })
        #expect(await module.calls.map(\.revision) == [1, 3], "Changed pins get a refresh of their own")
    }

    @Test func cancellingACallerCancelsTheRefresh() async throws {
        let module = ScriptedModule(answer: .hang)
        let host = ModuleHost(modules: [module])
        let task = Task { await host.refresh(request(1), moduleID: module.descriptor.id, enabled: true) }
        try await waitForCalls(module, 1)
        task.cancel()
        #expect(await task.value == .failure(.cancelled))
    }

    @Test func disablingCancelsTheRefreshInFlight() async throws {
        let module = ScriptedModule(answer: .hang)
        let host = ModuleHost(modules: [module])
        let id = module.descriptor.id
        let running = Task { await host.refresh(request(1), moduleID: id, enabled: true) }
        try await waitForCalls(module, 1)
        #expect(await host.refresh(request(2), moduleID: id, enabled: false) == .failure(.disabled))
        #expect(await running.value == .failure(.cancelled))
    }

    @Test func aRefreshThatTakesTooLongTimesOut() async {
        let module = ScriptedModule(answer: .hang)
        let host = ModuleHost(modules: [module], timeout: .milliseconds(50))
        #expect(await host.refresh(request(1), moduleID: module.descriptor.id, enabled: true) == .failure(.timedOut))
    }

    @Test func anOlderRevisionIsRejectedAfterANewerOneCommits() async {
        let module = ScriptedModule()
        let host = ModuleHost(modules: [module])
        let id = module.descriptor.id
        guard case .success = await host.refresh(request(5), moduleID: id, enabled: true) else {
            Issue.record("The newer refresh commits")
            return
        }
        #expect(await host.refresh(request(4, pins: ["x"]), moduleID: id, enabled: true) == .failure(.staleRevision))
    }

    @Test func anotherAccountCommitsNothing() async {
        let module = ScriptedModule(answer: .board(ModuleBoard(cards: [card("a")]), identity: "other"))
        let host = ModuleHost(modules: [module])
        let id = module.descriptor.id
        #expect(
            await host.refresh(request(1, expected: "Synthetic"), moduleID: id, enabled: true)
                == .failure(.identityMismatch(.init(account: "other"))))
        await module.set(.throwing(.identityMismatch(.init(account: "thrown"))))
        #expect(
            await host.refresh(request(2, expected: "synthetic"), moduleID: id, enabled: true)
                == .failure(.identityMismatch(.init(account: "thrown"))))
        await module.set(.board(.init(), identity: "SYNTHETIC"))
        guard case .success = await host.refresh(request(3, expected: "synthetic"), moduleID: id, enabled: true) else {
            Issue.record("The same account in another case is accepted")
            return
        }
    }

    @Test func aResultThatBreaksALimitIsRejectedWhole() async {
        let module = ScriptedModule()
        let host = ModuleHost(modules: [module])
        let id = module.descriptor.id
        let broken: [ModuleBoard] = [
            ModuleBoard(cards: (0...1_000).map { card("c\($0)") }),
            ModuleBoard(cards: [card("a"), card("a")]),
            ModuleBoard(cards: [card(String(repeating: "x", count: 257))]),
            ModuleBoard(cards: [card("a", section: "elsewhere")]),
            ModuleBoard(cards: [card("a", title: String(repeating: "t", count: 513))]),
            ModuleBoard(cards: [card("a", link: "file:///etc/hosts")]),
            ModuleBoard(cards: [card("a", link: "https://user:secret@example.com")]),
            ModuleBoard(banners: (0..<4).map { ModuleBanner("b\($0)") }),
        ]
        for (index, board) in broken.enumerated() {
            await module.set(.board(board, identity: nil))
            let outcome = await host.refresh(request(UInt64(index + 1)), moduleID: id, enabled: true)
            guard case .failure(.invalidResult) = outcome else {
                Issue.record("Board \(index) should be rejected")
                continue
            }
        }
        await module.set(.board(ModuleBoard(cards: [card("w", section: watchingSectionID)]), identity: nil))
        guard case .success = await host.refresh(request(100), moduleID: id, enabled: true) else {
            Issue.record("Cards may join the shared Watching section")
            return
        }
    }

    @Test func aFailedRefreshSaysWhy() async {
        let module = ScriptedModule(answer: .throwing(.failed("Synthetic failure")))
        let host = ModuleHost(modules: [module])
        #expect(
            await host.refresh(request(1), moduleID: module.descriptor.id, enabled: true)
                == .failure(.failed("Synthetic failure")))
        #expect(await host.refresh(request(1), moduleID: "org.stow.missing", enabled: true) == .failure(.unavailable))
    }
}
