import Foundation
import StowExtensionSDK

public enum ModuleFailure: Error, Equatable, Sendable {
    case disabled, unavailable, unsupportedVersion, invalidManifest
    case timedOut, cancelled, staleRevision
    /// The result broke a limit; nothing from it was used.
    case invalidResult(String)
    /// The module read as another account; nothing from it was used.
    case identityMismatch(ModuleIdentity)
    case failed(String)

    /// What the board says after a failed refresh.
    public var message: String {
        switch self {
        case .disabled: "This module is off."
        case .unavailable: "This module isn't available."
        case .unsupportedVersion, .invalidManifest: "This module can't run in this version of Stow."
        case .timedOut: "The refresh took too long. Cached cards are retained."
        case .cancelled: "The refresh was cancelled. Cached cards are retained."
        case .staleRevision: "A newer refresh replaced this one."
        case .invalidResult(let problem):
            "The refresh returned data Stow can't show\(problem.isEmpty ? "" : ": \(problem)"). Cached cards are retained."
        case .identityMismatch(let identity): "This module is signed in as \(identity.account)."
        case .failed(let message): message
        }
    }
}

/// Compiled-in modules, checked once. Statically linked modules are trusted code; this is not a sandbox.
public struct ModuleRegistry: Sendable {
    public let manifests: [String: ModuleManifest]
    /// What each usable module is called.
    public let names: [String: String]
    public let failures: [String: ModuleFailure]
    let modules: [String: any StowModule]

    public init(modules: [any StowModule]) {
        var registered: [String: any StowModule] = [:]
        var manifests: [String: ModuleManifest] = [:]
        var failures: [String: ModuleFailure] = [:]
        var seen = Set<String>()
        for module in modules {
            let descriptor = module.descriptor
            let id = descriptor.id
            let failure: ModuleFailure? =
                if !seen.insert(id).inserted || id.isEmpty || id.utf8.count > 255 || descriptor.name.isEmpty {
                    .invalidManifest
                } else if descriptor.apiVersion != 2 {
                    .unsupportedVersion
                } else if !Self.valid(module.manifest) {
                    .invalidManifest
                } else {
                    nil
                }
            if let failure {
                failures[id] = failure
                registered[id] = nil
                manifests[id] = nil
            } else {
                registered[id] = module
                manifests[id] = module.manifest
            }
        }
        self.modules = registered
        names = registered.mapValues(\.descriptor.name)
        self.manifests = manifests
        self.failures = failures
    }

    private static func valid(_ manifest: ModuleManifest) -> Bool {
        let ids = manifest.sections.map(\.id)
        return !ids.isEmpty && Set(ids).count == ids.count && !ids.contains(watchingSectionID)
            && ids.allSatisfy { !$0.isEmpty && $0.utf8.count <= 64 } && !manifest.enableTitle.isEmpty
            && manifest.refresh.intervalSeconds >= 60
    }
}

/// What a refresh brought.
public struct ModuleAnswer: Equatable, Sendable {
    /// The request it answers: the caller's own, or the one of the refresh that was already running.
    public var request: ModuleRequest
    public var outcome: Result<ModuleRefreshResult, ModuleFailure>
    /// The refresh that was running asked for something else. Keep what it brought, then ask again from that.
    public var needsFollowup = false
}

extension ModuleBoard {
    /// The cards as last seen, for when the module can't draw them: nothing on them says how things stand now.
    public var unconfirmed: ModuleBoard {
        var board = self
        for index in board.cards.indices {
            board.cards[index].isStale = true
            board.cards[index].status = nil
            board.cards[index].indicator = nil
            board.cards[index].outline = nil
            board.cards[index].badge = nil
        }
        return board
    }
}

/// Runs modules for the host: one refresh in flight per instance, a timeout, revisions, limits and identity checks.
/// Cancelling any caller cancels the shared refresh, as a trusted in-process module must honor cancellation.
public actor ModuleHost {
    public nonisolated let registry: ModuleRegistry
    private let timeoutOverride: Duration?
    private struct Key: Hashable {
        var moduleID: String
        var instanceID: UUID
    }
    /// What makes two requests ask for the same refresh.
    private struct Inputs: Equatable {
        var configuration: JSONValue
        var data: ModuleData
        var pins: [ModulePin]
        var facetSelections: [String: [String]]
        var expectedIdentity: ModuleIdentity?

        init(_ request: ModuleRequest) {
            configuration = request.configuration
            data = request.data
            pins = request.pins
            facetSelections = request.facetSelections
            expectedIdentity = request.expectedIdentity
        }
    }
    private struct Flight {
        var id: UUID
        var request: ModuleRequest
        var task: Task<ModuleRefreshResult, any Error>
    }
    private var flights: [Key: Flight] = [:]
    private var committed: [Key: UInt64] = [:]
    private struct TimedOut: Error {}

    /// `timeout` replaces each manifest's refresh timeout, for tests.
    public init(modules: [any StowModule], timeout: Duration? = nil) {
        registry = ModuleRegistry(modules: modules)
        timeoutOverride = timeout
    }

    /// Starts a refresh, or joins the one in flight. Data is never handed from one request to the next here, because
    /// only the caller knows what it kept.
    public func refresh(_ request: ModuleRequest, moduleID: String, enabled: Bool) async -> ModuleAnswer {
        let key = Key(moduleID: moduleID, instanceID: request.instanceID)
        guard enabled else {
            cancel(key)
            return ModuleAnswer(request: request, outcome: .failure(.disabled))
        }
        let module: any StowModule
        let manifest: ModuleManifest
        switch registered(moduleID) {
        case .failure(let failure): return ModuleAnswer(request: request, outcome: .failure(failure))
        case .success(let found): (module, manifest) = found
        }
        let current: Flight
        let needsFollowup: Bool
        if let flight = flights[key] {
            current = flight
            needsFollowup = Inputs(flight.request) != Inputs(request)
        } else {
            let timeout = timeoutOverride ?? .seconds(min(300, max(10, manifest.refresh.timeoutSeconds)))
            current = Flight(id: UUID(), request: request, task: Task { try await Self.run(module, request, timeout) })
            needsFollowup = false
            flights[key] = current
        }
        let outcome: Result<ModuleRefreshResult, ModuleFailure>
        do {
            let result = try await withTaskCancellationHandler {
                try await current.task.value
            } onCancel: {
                current.task.cancel()
            }
            if Task.isCancelled { throw CancellationError() }
            outcome = .success(result)
        } catch {
            outcome = .failure(Self.failure(for: error))
        }
        if flights[key]?.id == current.id { flights[key] = nil }
        let isCancelled = outcome == .failure(.cancelled)
        return ModuleAnswer(
            request: current.request, outcome: accept(outcome, key: key, request: current.request),
            needsFollowup: needsFollowup && !isCancelled)
    }

    /// The board the request draws. One that breaks a limit is refused, except that a detail row whose link isn't a
    /// web address only loses the link.
    public nonisolated func render(_ request: ModuleRequest, moduleID: String) -> Result<ModuleBoard, ModuleFailure> {
        registered(moduleID).flatMap { module, manifest in
            Self.catching { Self.withoutBadDetailLinks(try module.render(request)) }.flatMap { board in
                Self.problem(with: board, manifest: manifest).map { .failure(.invalidResult($0)) } ?? .success(board)
            }
        }
    }

    /// The request's data once it follows `change`.
    public nonisolated func apply(
        _ change: ModuleChange, to request: ModuleRequest, moduleID: String
    ) -> Result<ModuleData, ModuleFailure> {
        registered(moduleID).flatMap { module, _ in Self.catching { try module.apply(change, to: request) } }
    }

    /// One item's details, as the module wants them handed back.
    public nonisolated func details(
        _ request: ModuleDetailsRequest, moduleID: String
    ) async -> Result<JSONValue, ModuleFailure> {
        switch registered(moduleID) {
        case .failure(let failure): return .failure(failure)
        case .success(let (module, _)):
            do { return .success(try await module.details(request)) } catch {
                return .failure(Self.failure(for: error))
            }
        }
    }

    private nonisolated func registered(_ id: String) -> Result<(any StowModule, ModuleManifest), ModuleFailure> {
        guard let module = registry.modules[id], let manifest = registry.manifests[id] else {
            return .failure(registry.failures[id] ?? .unavailable)
        }
        return .success((module, manifest))
    }

    private static func catching<T>(_ work: () throws -> T) -> Result<T, ModuleFailure> {
        do { return .success(try work()) } catch { return .failure(failure(for: error)) }
    }

    public func cancel(moduleID: String, instanceID: UUID) { cancel(Key(moduleID: moduleID, instanceID: instanceID)) }

    private func cancel(_ key: Key) {
        flights.removeValue(forKey: key)?.task.cancel()
    }

    private func accept(
        _ outcome: Result<ModuleRefreshResult, ModuleFailure>, key: Key, request: ModuleRequest
    ) -> Result<ModuleRefreshResult, ModuleFailure> {
        guard case .success(let result) = outcome else { return outcome }
        if let latest = committed[key], result.revision < latest { return .failure(.staleRevision) }
        if let expected = request.expectedIdentity {
            guard let identity = result.identity else { return .failure(.invalidResult("no account")) }
            guard identity.matches(expected) else { return .failure(.identityMismatch(identity)) }
        }
        // Data that can't be drawn is refused whole.
        var drawn = request
        drawn.data = result.data
        drawn.expectedIdentity = result.identity
        drawn.isStale = false
        if case .failure(let failure) = render(drawn, moduleID: key.moduleID) { return .failure(failure) }
        committed[key] = result.revision
        return .success(result)
    }

    private static func run(
        _ module: any StowModule, _ request: ModuleRequest, _ timeout: Duration
    ) async throws -> ModuleRefreshResult {
        try await withThrowingTaskGroup(of: ModuleRefreshResult.self) { group in
            group.addTask { try await module.refresh(request) }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw TimedOut()
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
    }

    private static func failure(for error: any Error) -> ModuleFailure {
        switch error {
        case is CancellationError: .cancelled
        case is TimedOut: .timedOut
        case let failure as ModuleFailure: failure
        case ModuleError.identityMismatch(let identity): .identityMismatch(identity)
        case ModuleError.failed(let message): .failed(message)
        case ModuleError.unsupported: .failed("This module can't do that.")
        default: .failed(error.localizedDescription)
        }
    }

    /// Why a board breaks the host's limits, or nil when it doesn't.
    public static func problem(with board: ModuleBoard, manifest: ModuleManifest) -> String? {
        let sections = Set(manifest.sections.map(\.id) + [watchingSectionID])
        guard board.cards.count <= 1_000 else { return "more than 1,000 cards" }
        guard board.banners.count <= 3, board.banners.allSatisfy({ $0.text.utf8.count <= 512 }) else {
            return "more than 3 banners, or one over 512 bytes"
        }
        var ids = Set<String>()
        for card in board.cards {
            guard (1...256).contains(card.id.utf8.count) else { return "a card ID that's empty or over 256 bytes" }
            guard ids.insert(card.id).inserted else { return "two cards with the same ID" }
            guard sections.contains(card.sectionID) else { return "a card in a section the manifest doesn't have" }
            guard (1...1_024).contains(card.title.utf8.count) else {
                return "a card title that's empty or over 1,024 bytes"
            }
            guard (card.summary?.utf8.count ?? 0) <= 2_048, card.eyebrow.count <= 8,
                card.eyebrow.allSatisfy({ $0.text.utf8.count <= 256 })
            else { return "a card with too much text" }
            guard card.links.count <= 8, ([card.link].compactMap { $0 } + card.links.map(\.url)).allSatisfy(isWebLink)
            else { return "a card with more than 8 links, or one that isn't a web address" }
            guard (card.badge?.count ?? 0) >= 0 else { return "a card badge below zero" }
            if let problem = card.details.flatMap(problem(with:)) { return problem }
        }
        return nil
    }

    private static func problem(with details: ModuleDetails) -> String? {
        guard details.blocks.count <= 8 else { return "more than 8 blocks in a card's details" }
        for block in details.blocks {
            guard block.rows.count <= 500 else { return "more than 500 rows in a block of details" }
            guard (block.quote?.text.utf8.count ?? 0) <= 8_192,
                block.rows.allSatisfy({ $0.label.utf8.count <= 1_024 && ($0.value?.utf8.count ?? 0) <= 1_024 })
            else { return "details with too much text" }
        }
        return nil
    }

    private static func withoutBadDetailLinks(_ board: ModuleBoard) -> ModuleBoard {
        func isBad(_ row: DetailRow) -> Bool { row.url.map { !isWebLink($0) } ?? false }
        var board = board
        for (index, card) in board.cards.enumerated() {
            guard var details = card.details, details.blocks.contains(where: { $0.rows.contains(where: isBad) })
            else { continue }
            for block in details.blocks.indices {
                for row in details.blocks[block].rows.indices where isBad(details.blocks[block].rows[row]) {
                    details.blocks[block].rows[row].url = nil
                }
            }
            board.cards[index].details = details
        }
        return board
    }

    /// An http or https address with a host and no user info, at most 2,048 bytes, read the way it's opened.
    static func isWebLink(_ string: String) -> Bool {
        guard string.utf8.count <= 2_048, let url = URL(string: string),
            let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            url.host?.isEmpty == false, url.user == nil, url.password == nil
        else { return false }
        return true
    }
}
