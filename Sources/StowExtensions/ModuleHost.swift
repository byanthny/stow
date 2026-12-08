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
        case .invalidResult: "The refresh returned data Stow can't show. Cached cards are retained."
        case .identityMismatch(let identity): "This module is signed in as \(identity.account)."
        case .failed(let message): message
        }
    }
}

/// Compiled-in modules, checked once. Statically linked modules are trusted code; this is not a sandbox.
public struct ModuleRegistry: Sendable {
    public let manifests: [String: ModuleManifest]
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
        var state: ModuleState
        var pins: [ModulePin]
        var facetSelections: [String: [String]]
        var expectedIdentity: ModuleIdentity?

        init(_ request: ModuleRequest) {
            configuration = request.configuration
            state = request.state
            pins = request.pins
            facetSelections = request.facetSelections
            expectedIdentity = request.expectedIdentity
        }
    }
    private struct Flight {
        var id: UUID
        var inputs: Inputs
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

    public func refresh(
        _ request: ModuleRequest, moduleID: String, enabled: Bool
    ) async -> Result<ModuleRefreshResult, ModuleFailure> {
        let key = Key(moduleID: moduleID, instanceID: request.instanceID)
        guard enabled else {
            cancel(key)
            return .failure(.disabled)
        }
        if let failure = registry.failures[moduleID] { return .failure(failure) }
        guard let module = registry.modules[moduleID], let manifest = registry.manifests[moduleID] else {
            return .failure(.unavailable)
        }
        let inputs = Inputs(request)
        let current: Flight
        let needsFollowup: Bool
        if let flight = flights[key] {
            current = flight
            needsFollowup = flight.inputs != inputs
        } else {
            let timeout = timeoutOverride ?? .seconds(min(300, max(10, manifest.refresh.timeoutSeconds)))
            current = Flight(id: UUID(), inputs: inputs, task: Task { try await Self.run(module, request, timeout) })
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
        if case .failure(.cancelled) = outcome { return outcome }
        if needsFollowup { return await refresh(request, moduleID: moduleID, enabled: enabled) }
        return accept(outcome, key: key, request: request, manifest: manifest)
    }

    /// The board from saved state alone. Results that break a limit are refused.
    public func render(_ request: ModuleRequest, moduleID: String) async -> Result<ModuleBoard, ModuleFailure> {
        if let failure = registry.failures[moduleID] { return .failure(failure) }
        guard let module = registry.modules[moduleID], let manifest = registry.manifests[moduleID] else {
            return .failure(.unavailable)
        }
        do {
            let board = try await module.render(request)
            if let problem = Self.problem(with: board, manifest: manifest) { return .failure(.invalidResult(problem)) }
            return .success(board)
        } catch {
            return .failure(Self.failure(for: error))
        }
    }

    public func details(_ request: ModuleDetailsRequest, moduleID: String) async -> Result<ModuleDetails, ModuleFailure>
    {
        guard let module = registry.modules[moduleID] else { return .failure(registry.failures[moduleID] ?? .unavailable) }
        do {
            let details = try await module.details(request)
            guard details.blocks.count <= 8 else { return .failure(.invalidResult("Too many detail blocks")) }
            return .success(details)
        } catch {
            return .failure(Self.failure(for: error))
        }
    }

    public func cancel(moduleID: String, instanceID: UUID) { cancel(Key(moduleID: moduleID, instanceID: instanceID)) }

    private func cancel(_ key: Key) {
        flights.removeValue(forKey: key)?.task.cancel()
    }

    private func accept(
        _ outcome: Result<ModuleRefreshResult, ModuleFailure>, key: Key, request: ModuleRequest,
        manifest: ModuleManifest
    ) -> Result<ModuleRefreshResult, ModuleFailure> {
        guard case .success(let result) = outcome else { return outcome }
        if let latest = committed[key], result.revision < latest { return .failure(.staleRevision) }
        if let expected = request.expectedIdentity {
            guard let identity = result.identity else { return .failure(.invalidResult("No account")) }
            guard identity.matches(expected) else { return .failure(.identityMismatch(identity)) }
        }
        if let problem = Self.problem(with: result.board, manifest: manifest) {
            return .failure(.invalidResult(problem))
        }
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
        guard board.cards.count <= 1_000 else { return "Too many cards" }
        guard board.banners.count <= 3, board.banners.allSatisfy({ $0.text.utf8.count <= 512 }) else {
            return "Too many or too long banners"
        }
        var ids = Set<String>()
        for card in board.cards {
            guard (1...256).contains(card.id.utf8.count), ids.insert(card.id).inserted else { return "Bad card ID" }
            guard sections.contains(card.sectionID) else { return "Unknown section" }
            guard (1...512).contains(card.title.utf8.count) else { return "Bad card title" }
            guard (card.summary?.utf8.count ?? 0) <= 1_024, card.eyebrow.count <= 8,
                card.eyebrow.allSatisfy({ $0.text.utf8.count <= 256 })
            else { return "Card text too long" }
            guard card.links.count <= 8, ([card.link].compactMap { $0 } + card.links.map(\.url)).allSatisfy(isWebLink)
            else { return "Bad card link" }
        }
        return nil
    }

    /// An http or https address with a host and no user info, at most 2,048 bytes.
    static func isWebLink(_ string: String) -> Bool {
        guard string.utf8.count <= 2_048, let components = URLComponents(string: string),
            let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
            components.host?.isEmpty == false, components.user == nil, components.password == nil
        else { return false }
        return true
    }
}
