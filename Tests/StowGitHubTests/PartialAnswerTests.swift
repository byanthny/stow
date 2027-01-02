import Foundation
import StowCore
import StowExtensionSDK
import Testing

@testable import StowGitHub

/// Asks for more pages everywhere, names the login only when asked, and records the queries.
private actor RecordingTransport: GraphQLTransport {
    private(set) var queries: [String] = []
    func execute(query: String, variables: [String: GraphQLValue]) async throws -> GraphQLResponse {
        queries.append(query)
        let page = #""pageInfo":{"hasNextPage":false,"endCursor":null}"#
        let more = #""pageInfo":{"hasNextPage":true,"endCursor":"next"}"#
        let authored = query.contains("StowViewer") ? more : page
        let login =
            query.contains("viewer {")
            ? #""viewer":{"id":"ID","login":"synthetic","pullRequests":{"nodes":[],\#(authored)}},"# : ""
        let card =
            #"{"id":"x","number":1,"title":"Synthetic","url":"u","state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","reviewDecision":null,"headRefOid":"h","author":{"login":"other"},"repository":{"name":"app","owner":{"login":"example"}},"statusCheckRollup":null,"reviewRequests":{"nodes":[],\#(more)}}"#
        let data =
            query.contains("StowReviewerPage")
            ? #""node":{"reviewRequests":{"nodes":[],\#(page)}}"#
            : #""search":{"issueCount":0,"nodes":[],\#(page)},"pr0":{"pullRequest":\#(card)}"#
        return .init(body: Data(#"{"data":{\#(login)\#(data)}}"#.utf8), exitCode: 0)
    }
}

/// Answers each query by what it asks for.
private actor AnsweringTransport: GraphQLTransport {
    private let answer: @Sendable (String) -> GraphQLResponse
    init(_ answer: @escaping @Sendable (String) -> GraphQLResponse) { self.answer = answer }
    func execute(query: String, variables: [String: GraphQLValue]) async throws -> GraphQLResponse { answer(query) }
}

@Suite("Partial GitHub answers")
struct PartialAnswerTests {
    private static let pageInfo = #""pageInfo":{"hasNextPage":false,"endCursor":null}"#
    private static let noPullRequests = viewer([])

    private static func answer(_ json: String, exit: Int32 = 0) -> GraphQLResponse {
        .init(body: Data(json.utf8), exitCode: exit)
    }
    private static func viewer(_ nodes: [String], errors: String? = nil) -> GraphQLResponse {
        let errors = errors.map { #","errors":[\#($0)]"# } ?? ""
        return answer(
            #"{"data":{"viewer":{"id":"ID","login":"synthetic","pullRequests":{"nodes":[\#(nodes.joined(separator: ","))],\#(pageInfo)}}}\#(errors)}"#,
            exit: errors.isEmpty ? 0 : 1)
    }
    private static func search(_ nodes: [String] = [], login: String = "synthetic") -> GraphQLResponse {
        answer(
            #"{"data":{"viewer":{"login":"\#(login)"},"search":{"issueCount":\#(nodes.count),"nodes":[\#(nodes.joined(separator: ","))],\#(pageInfo)}}}"#
        )
    }
    private static func pullRequest(
        _ repository: String, _ number: Int, author: String = "synthetic", state: String = "OPEN",
        mergeable: String = "MERGEABLE", merge: String = "CLEAN", decision: String = "null",
        checks: String = #"{"state":"SUCCESS"}"#, requests: String = "", reviews: [String] = []
    ) -> String {
        let states = reviews.map { #"{"state":"\#($0)","commit":{"oid":"head"}}"# }.joined(separator: ",")
        return #"""
            {"id":"\#(repository)-\#(number)","number":\#(number),"title":"Synthetic \#(number)","url":"u","state":"\#(state)","isDraft":false,"mergeable":"\#(mergeable)","mergeStateStatus":"\#(merge)","reviewDecision":\#(decision),"createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-02T00:00:00Z","headRefOid":"head","author":{"login":"\#(author)"},"repository":{"name":"\#(repository)","owner":{"login":"example"}},"statusCheckRollup":\#(checks),"reviewRequests":{"nodes":[\#(requests)],\#(pageInfo)},"reviewThreads":{"totalCount":0,"nodes":[]},"latestOpinionatedReviews":{"totalCount":\#(reviews.count),"nodes":[\#(states)]}}
            """#
    }
    /// The answer to a request for cards by name: each alias's pull request, or what went wrong with it.
    private static func byName(_ query: String, _ find: (String) -> String?) -> GraphQLResponse {
        var (found, errors) = ([String](), [String]())
        let asked = query.components(separatedBy: "name:\"").dropFirst().map { $0.components(separatedBy: "\"")[0] }
        for (index, repository) in asked.enumerated() {
            found.append(#""pr\#(index)":\#(find(repository).map { #"{"pullRequest":\#($0)}"# } ?? "null")"#)
            if find(repository) == nil {
                errors.append(#"{"type":"NOT_FOUND","path":["pr\#(index)"],"message":"Synthetic"}"#)
            }
        }
        let list = errors.isEmpty ? "" : #","errors":[\#(errors.joined(separator: ","))]"#
        return answer(#"{"data":{\#(found.joined(separator: ","))}\#(list)}"#, exit: errors.isEmpty ? 0 : 1)
    }

    private func reference(_ repository: String, _ number: Int) -> PullRequestReference {
        .init(owner: "example", repository: repository, number: number)
    }

    private func refresh(
        _ saved: [PullRequestSnapshot] = [], pins: [PullRequestReference] = [],
        answer: @escaping @Sendable (String) -> GraphQLResponse
    ) async throws -> (cards: [PullRequestSnapshot], result: ModuleRefreshResult) {
        let module = GitHubModule(client: GHClient(transport: AnsweringTransport(answer)))
        let result = try await module.refresh(
            ModuleRequest(
                instanceID: UUID(), revision: 1, configuration: GitHubModuleConfiguration().json,
                data: ModuleData(state: try GitHubModuleState(pullRequests: saved).moduleState),
                pins: pins.map(\.modulePin), expectedIdentity: ModuleIdentity(account: "synthetic")))
        return (try GitHubModuleState(result.data.state).pullRequests, result)
    }

    @Test func changesRequestedWithoutADecisionNeedYou() async throws {
        let (cards, _) = try await refresh { query in
            query.contains("StowViewer")
                ? Self.viewer([Self.pullRequest("app", 1, reviews: ["CHANGES_REQUESTED"])]) : Self.search()
        }
        #expect(cards.map { classify($0).reason } == [.changesRequested])
    }

    @Test func aPullRequestThatIsNotFoundLeavesTheOthersFreshAndGoesOnceUnpinned() async throws {
        let (good, missing) = (reference("good", 2), reference("typo", 9))
        let answer: @Sendable (String) -> GraphQLResponse = { query in
            if query.contains("StowViewer") { return Self.noPullRequests }
            guard query.contains("StowPinned") else { return Self.search() }
            return Self.byName(query) { $0 == "good" ? Self.pullRequest("good", 2, author: "other") : nil }
        }
        var (cards, result) = try await refresh(pins: [good, missing], answer: answer)
        #expect(cards.first { $0.id == good.id }?.isStale == false)
        #expect(cards.first { $0.id == missing.id }?.isUnavailable == true)
        #expect(!result.isComplete)
        #expect(result.warning?.contains("example/typo #9") == true)
        (cards, result) = try await refresh(cards, pins: [good], answer: answer)
        #expect(cards.map(\.id) == [good.id])
        #expect(result.isComplete && result.warning == nil)
    }

    @Test func aKnownCardLeavesOnlyAfterItIsNotFoundTwice() async throws {
        let known = PullRequestSnapshot(reference: reference("gone", 3), title: "Synthetic", nodeID: "gone-3")
        let answer: @Sendable (String) -> GraphQLResponse = { query in
            if query.contains("StowViewer") { return Self.noPullRequests }
            return query.contains("StowPinned") ? Self.byName(query) { _ in nil } : Self.search()
        }
        var cards = try await refresh([known], answer: answer).cards
        #expect(cards.map(\.isUnavailable) == [true])
        #expect(cards.first?.title == "Synthetic")
        let pinned = try await refresh(cards, pins: [known.reference], answer: answer).cards
        #expect(pinned.map(\.id) == [known.id], "A pinned card stays")
        cards = try await refresh(cards, answer: answer).cards
        #expect(cards.isEmpty)
    }

    @Test func aRenamedRepositoryMovesItsCardAndPin() async throws {
        let (old, new) = (reference("old", 1), reference("new", 1))
        var known = PullRequestSnapshot(reference: old, title: "Synthetic", nodeID: "x", checksState: "FAILURE")
        known.details = PullRequestDetails(latestComment: "Synthetic")
        let (cards, result) = try await refresh([known], pins: [old]) { query in
            if query.contains("StowViewer") { return Self.viewer([Self.pullRequest("new", 1)]) }
            guard query.contains("StowPinned") else { return Self.search() }
            return Self.byName(query) { _ in Self.pullRequest("new", 1) }
        }
        #expect(cards.map(\.id) == [new.id])
        #expect(cards.first?.details == known.details)
        #expect(cards.first?.isStale == false)
        #expect(result.movedItems == [old.id: new.modulePin])
        #expect(result.isComplete)
    }

    @Test func whatGitHubCannotSayYetIsNotAFailedRefresh() async throws {
        let bot = #"{"requestedReviewer":{"__typename":"Bot"}}"#
        let merged = PullRequestSnapshot(reference: reference("done", 7), title: "Synthetic", nodeID: "done-7")
        let (cards, result) = try await refresh([merged]) { query in
            if query.contains("StowViewer") {
                return Self.viewer([
                    Self.pullRequest("working", 1, mergeable: "UNKNOWN", merge: "UNKNOWN"),
                    Self.pullRequest("bot", 2, requests: bot),
                ])
            }
            guard query.contains("StowPinned") else { return Self.search() }
            return Self.byName(query) { _ in
                Self.pullRequest("done", 7, state: "MERGED", mergeable: "UNKNOWN", merge: "UNKNOWN")
            }
        }
        #expect(result.isComplete)
        #expect(cards.count == 3)
        #expect(cards.allSatisfy { !$0.isStale })
        func reason(_ repository: String) -> AttentionReason? {
            cards.first { $0.reference.repository == repository }.map { classify($0).reason }
        }
        #expect(reason("working") == .readinessUnknown)
        #expect(reason("bot") == .readyToMerge)
        #expect(reason("done") == .merged)
    }

    @Test func aFieldGitHubWithheldKeepsWhatTheCardSaid() async throws {
        let good = try await refresh { query in
            query.contains("StowViewer")
                ? Self.viewer([
                    Self.pullRequest(
                        "app", 1, merge: "BLOCKED", decision: #""CHANGES_REQUESTED""#, checks: #"{"state":"FAILURE"}"#),
                    Self.pullRequest("lib", 2),
                ]) : Self.search()
        }.cards
        let error = #"{"type":"FORBIDDEN","path":["viewer","pullRequests","nodes",0,"statusCheckRollup"]}"#
        let (cards, result) = try await refresh(good) { query in
            let hole = Self.pullRequest("app", 1, merge: "BLOCKED", checks: "null")
            if query.contains("StowViewer") {
                return Self.viewer([hole, Self.pullRequest("lib", 2)], errors: error)
            }
            guard query.contains("StowPinned") else { return Self.search() }
            return Self.answer(
                #"{"data":{"pr0":{"pullRequest":\#(hole)}},"errors":[{"type":"FORBIDDEN","path":["pr0","pullRequest","statusCheckRollup"]}]}"#,
                exit: 1)
        }
        #expect(!result.isComplete)
        let app = try #require(cards.first { $0.reference.repository == "app" })
        #expect(app.isStale)
        #expect(classify(app).reason == .changesRequested)
        #expect(app.checksStatus.label == "Checks failing")
        let lib = try #require(cards.first { $0.reference.repository == "lib" })
        #expect(!lib.isStale, "An error about one pull request says nothing about the next")
        #expect(classify(lib).reason == .readyToMerge)
    }

    @Test func aLoginThatChangesDuringARefreshStopsIt() async throws {
        await #expect(throws: ModuleError.identityMismatch(ModuleIdentity(account: "other"))) {
            try await refresh { query in
                query.contains("StowViewer")
                    ? Self.noPullRequests : Self.search([Self.pullRequest("private", 1)], login: "other")
            }
        }
    }

    @Test func everyQueryAsksForTheLogin() async throws {
        let transport = RecordingTransport()
        _ = try await GHClient(transport: transport).refresh(
            pins: [reference("app", 1)], previous: [], expectedViewerLogin: "synthetic", includeReviewed: true)
        let queries = await transport.queries
        let names = Set(queries.compactMap { $0.split(separator: " ").dropFirst().first?.prefix { $0 != "(" } })
        #expect(names.count == 6, "\(names)")
        for query in queries { #expect(query.contains(/viewer \{ (id )?login/), "\(query.prefix(60))") }
    }

    @Test func anotherLoginOnALaterPageStopsTheRefresh() async throws {
        await #expect(throws: ModuleError.identityMismatch(ModuleIdentity(account: "other"))) {
            try await refresh { query in
                let login = query.contains("StowAuthored") ? "other" : "synthetic"
                let more = query.contains("StowViewer")
                return Self.answer(
                    #"{"data":{"viewer":{"id":"ID","login":"\#(login)","pullRequests":{"nodes":[],"pageInfo":{"hasNextPage":\#(more),"endCursor":"next"}}},"search":{"issueCount":0,"nodes":[],\#(Self.pageInfo)}}}"#
                )
            }
        }
    }

    @Test func everyGapKeepsWhatTheCardSaid() {
        let now = Date(timeIntervalSince1970: 1)
        var previous = PullRequestSnapshot(
            reference: reference("app", 1), title: "Synthetic", nodeID: "x", authorLogin: "other", isViewerAuthor: false,
            isDraft: false, mergeable: "CONFLICTING", mergeStateStatus: "DIRTY", reviewDecision: "REVIEW_REQUIRED",
            checksState: "FAILURE", checksKnown: true, hasDirectReviewRequest: true, createdAt: now, updatedAt: now)
        previous.latestReviewStates = ["CHANGES_REQUESTED"]
        previous.reviewActivity = ReviewActivity(threads: [])
        let hole = PullRequestSnapshot(reference: previous.reference, title: "Synthetic", isStale: true)
        let card = reconcileSnapshots(previous: [previous], incoming: [hole], pins: [], now: now).first
        #expect(card?.latestReviewStates == previous.latestReviewStates)
        #expect(card?.mergeable == "CONFLICTING")
        #expect(card?.mergeStateStatus == "DIRTY")
        #expect(card?.hasDirectReviewRequest == true)
        #expect(card?.reviewActivity == previous.reviewActivity)
        #expect(card?.authorLogin == "other" && card?.isViewerAuthor == false)
        #expect(card.map { classify($0).reason } == .reviewRequested)
    }

    @Test func detailsReadAsAnotherLoginAreRefused() async throws {
        let card = PullRequestSnapshot(reference: reference("app", 1), title: "Synthetic")
        let module = GitHubModule(
            client: GHClient(
                transport: AnsweringTransport { _ in
                    Self.answer(#"{"data":{"viewer":{"login":"other"},"repository":{"pullRequest":{}}}}"#)
                }))
        let request = ModuleDetailsRequest(
            instanceID: UUID(), itemID: card.id,
            data: ModuleData(state: try GitHubModuleState(pullRequests: [card]).moduleState),
            expectedIdentity: ModuleIdentity(account: "synthetic"))
        await #expect(throws: ModuleError.identityMismatch(ModuleIdentity(account: "other"))) {
            try await module.details(request)
        }
    }
}
