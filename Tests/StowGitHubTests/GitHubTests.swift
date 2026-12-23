import Foundation
import StowCore
import Testing

@testable import StowGitHub

private struct UnexpectedRequest: Error {}
private actor ScriptedTransport: GraphQLTransport {
    struct Step: Sendable {
        var contains: String
        var response: GraphQLResponse
        var cursor: String?
        init(_ contains: String, _ response: GraphQLResponse, cursor: String? = nil) {
            self.contains = contains
            self.response = response
            self.cursor = cursor
        }
    }
    var steps: [Step]
    private(set) var count = 0
    private(set) var queries: [String] = []
    init(_ steps: [Step]) { self.steps = steps }
    func execute(query: String, variables: [String: GraphQLValue]) async throws -> GraphQLResponse {
        guard !steps.isEmpty else { throw UnexpectedRequest() }
        let step = steps.removeFirst()
        count += 1
        queries.append(query)
        #expect(query.contains(step.contains))
        if let cursor = step.cursor { #expect(variables["cursor"] == .string(cursor)) }
        return step.response
    }
}

@Suite("StowGitHub synthetic transport tests")
struct GitHubTests {
    private func json(_ string: String, status: Int = 200, headers: [String: String] = [:], exit: Int32 = 0)
        -> GraphQLResponse
    {
        .init(body: Data(string.utf8), statusCode: status, headers: headers, exitCode: exit)
    }
    private func fixture() throws -> GraphQLValue {
        let url = try #require(Bundle.module.url(forResource: "null-checks", withExtension: "json"))
        return try JSONDecoder().decode(GraphQLValue.self, from: Data(contentsOf: url))
    }
    private func encoded(_ value: GraphQLValue, exit: Int32 = 0, headers: [String: String] = [:]) throws
        -> GraphQLResponse
    {
        .init(body: try JSONEncoder().encode(value), headers: headers, exitCode: exit)
    }
    private var emptySearch: GraphQLResponse {
        json(#"{"data":{"search":{"issueCount":0,"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}"#)
    }
    private func updatingNode(_ root: GraphQLValue, _ changes: [String: GraphQLValue]) -> GraphQLValue {
        var object = root.object
        var data = root["data"].object
        var viewer = root["data"]["viewer"].object
        var prs = root["data"]["viewer"]["pullRequests"].object
        var node = root["data"]["viewer"]["pullRequests"]["nodes"].array[0].object
        node.merge(changes) { _, new in new }
        prs["nodes"] = .array([.object(node)])
        viewer["pullRequests"] = .object(prs)
        data["viewer"] = .object(viewer)
        object["data"] = .object(data)
        return .object(object)
    }
    /// The fixture's pull request as `example/<repository>#<number>`, with `changes` applied.
    private func pullRequest(_ repository: String, _ number: Int, _ changes: [String: GraphQLValue] = [:]) throws
        -> GraphQLValue
    {
        var node = try fixture()["data"]["viewer"]["pullRequests"]["nodes"].array[0].object
        node["id"] = .string("synthetic-\(repository)-\(number)")
        node["number"] = .integer(number)
        node["repository"] = .object(["name": .string(repository), "owner": .object(["login": .string("example")])])
        node.merge(changes) { _, new in new }
        return .object(node)
    }

    @Test func explicitNullRollupAndReviewDecisionAreKnown() async throws {
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [], previous: [])
        let snapshot = try #require(result.snapshots.first)
        #expect(result.isComplete)
        #expect(snapshot.checksKnown)
        #expect(snapshot.checksState == nil)
        #expect(snapshot.reviewDecision == nil)
        #expect(snapshot.readinessIsComplete)
        #expect(!snapshot.isStale)
        #expect(snapshot.hasDirectReviewRequest == false)
    }

    @Test func cliIncludeHeadersPreserveNonzeroPartialBodies() throws {
        let raw = Data(
            "HTTP/2.0 403 Forbidden\r\nX-RateLimit-Remaining: 0\r\nRetry-After: 120\r\n\r\n{\"data\":{\"synthetic\":true},\"errors\":[{\"type\":\"RATE_LIMITED\"}]}"
                .utf8)
        let response = GHProcessTransport.decodeCLIOutput(raw, exitCode: 1)
        #expect(response.statusCode == 403)
        #expect(response.headers["x-ratelimit-remaining"] == "0")
        #expect(response.headers["retry-after"] == "120")
        #expect(response.exitCode == 1)
        let body = try JSONDecoder().decode(GraphQLValue.self, from: response.body)
        #expect(body["data"]["synthetic"].bool == true)
    }

    @Test func unknownEnumsRemainVerbatimAndCannotBecomeReady() async throws {
        let response = updatingNode(
            try fixture(), ["mergeStateStatus": .string("FUTURE_STATE"), "reviewDecision": .string("FUTURE_REVIEW")])
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(response)), .init("StowReviewRequests", emptySearch),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [], previous: [])
        let snapshot = try #require(result.snapshots.first)
        #expect(snapshot.mergeStateStatus == "FUTURE_STATE")
        #expect(snapshot.reviewDecision == "FUTURE_REVIEW")
        #expect(snapshot.isStale)
        #expect(!snapshot.readinessIsComplete)
    }

    @Test func authoredConnectionConfirmsViewerAuthorInsteadOfAssuming() async throws {
        let response = updatingNode(try fixture(), ["author": .object(["login": .string("somebody-else")])])
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(response)), .init("StowReviewRequests", emptySearch),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [], previous: [])
        #expect(result.isComplete)
        #expect(result.snapshots.isEmpty)
    }

    @Test func missingRollupDiffersFromExplicitNull() async throws {
        var root = try fixture().object
        var data = root["data"]!.object
        var viewer = root["data"]!["viewer"].object
        var connection = viewer["pullRequests"]!.object
        var node = connection["nodes"]!.array[0].object
        node.removeValue(forKey: "statusCheckRollup")
        connection["nodes"] = .array([.object(node)])
        viewer["pullRequests"] = .object(connection)
        data["viewer"] = .object(viewer)
        root["data"] = .object(data)
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(.object(root))), .init("StowReviewRequests", emptySearch),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [], previous: [])
        #expect(result.snapshots.first?.checksKnown == false)
        #expect(result.snapshots.first?.readinessIsComplete == false)
    }

    @Test func partialNonzeroGraphQLEnvelopeKeepsDataAndPreviousCards() async throws {
        var root = try fixture().object
        root["errors"] = .array([
            .object(["message": .string("Synthetic inaccessible field"), "path": .array([.string("viewer")])])
        ])
        let previous = PullRequestSnapshot(
            reference: .init(owner: "example", repository: "older", number: 2), title: "Previously known")
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(.object(root), exit: 1)), .init("StowReviewRequests", emptySearch),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [], previous: [previous])
        #expect(!result.isComplete)
        #expect(result.snapshots.count == 2)
        #expect(result.snapshots.allSatisfy { $0.isStale })
        #expect(result.snapshots.allSatisfy { !$0.readinessIsComplete })
    }

    @Test func onlyDirectUserRequestsCountAndReviewRequestsPaginate() async throws {
        let firstRequests = GraphQLValue.object([
            "nodes": .array([
                .object([
                    "requestedReviewer": .object([
                        "__typename": .string("Team"), "id": .string("viewer-synthetic"), "name": .string("Team"),
                    ])
                ])
            ]),
            "pageInfo": .object(["hasNextPage": .bool(true), "endCursor": .string("review-page-2")]),
        ])
        let response = updatingNode(try fixture(), ["reviewRequests": firstRequests])
        let page = json(
            #"{"data":{"node":{"reviewRequests":{"nodes":[{"requestedReviewer":{"__typename":"User","id":"viewer-synthetic","login":"synthetic-viewer"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}"#
        )
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(response)), .init("StowReviewRequests", emptySearch),
            .init("StowReviewerPage", page, cursor: "review-page-2"),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [], previous: [])
        #expect(result.isComplete)
        #expect(result.snapshots.first?.hasDirectReviewRequest == true)
        #expect(await transport.count == 3)
    }

    @Test func listsAskForSmallPagesAndPageReviewRequestsOnward() async throws {
        let teams = (0..<10).map { index in
            GraphQLValue.object([
                "requestedReviewer": .object([
                    "__typename": .string("Team"), "id": .string("team-\(index)"),
                    "name": .string("Synthetic team \(index)"),
                ])
            ])
        }
        let requested = try pullRequest(
            "requested", 5,
            [
                "author": .object(["login": .string("synthetic-author")]),
                "reviewRequests": .object([
                    "nodes": .array(teams),
                    "pageInfo": .object(["hasNextPage": .bool(true), "endCursor": .string("review-page-2")]),
                ]),
            ])
        let search = GraphQLValue.object([
            "data": .object([
                "search": .object([
                    "issueCount": .integer(1), "nodes": .array([requested]),
                    "pageInfo": .object(["hasNextPage": .bool(false), "endCursor": .null]),
                ])
            ])
        ])
        let page = json(
            #"{"data":{"node":{"reviewRequests":{"nodes":[{"requestedReviewer":{"__typename":"User","id":"viewer-synthetic","login":"synthetic-viewer"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}"#
        )
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", try encoded(search)),
            .init("StowReviewerPage", page, cursor: "review-page-2"),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [], previous: [])
        #expect(result.isComplete)
        let card = try #require(result.snapshots.first { $0.reference.repository == "requested" })
        #expect(card.hasDirectReviewRequest == true)
        #expect(card.readinessIsComplete)
        let list = try #require(await transport.queries.first)
        #expect(list.contains("pullRequests(first:25,"))
        #expect(list.contains("reviewRequests(first:10)"))
        #expect(await transport.count == 3)
    }

    @Test func authoredAndSearchConnectionsPaginate() async throws {
        var root = try fixture().object
        var data = try fixture()["data"].object
        var viewer = data["viewer"]!.object
        var prs = viewer["pullRequests"]!.object
        prs["pageInfo"] = .object(["hasNextPage": .bool(true), "endCursor": .string("authored-2")])
        viewer["pullRequests"] = .object(prs)
        data["viewer"] = .object(viewer)
        root["data"] = .object(data)
        let authored = json(
            #"{"data":{"viewer":{"pullRequests":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}"#)
        let search = json(
            #"{"data":{"search":{"issueCount":101,"nodes":[],"pageInfo":{"hasNextPage":true,"endCursor":"search-2"}}}}"#
        )
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(.object(root))), .init("StowAuthored", authored, cursor: "authored-2"),
            .init("StowReviewRequests", search), .init("StowReviewRequests", emptySearch, cursor: "search-2"),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [], previous: [])
        #expect(result.isComplete)
        #expect(await transport.count == 4)
    }

    @Test func listsBringTheLastTenReviewThreadsWithoutCommentText() async throws {
        let comment: GraphQLValue = .object([
            "author": .object(["login": .string("reviewer")]), "createdAt": .string("2026-01-03T00:00:00Z"),
        ])
        let threads: GraphQLValue = .object([
            "totalCount": .integer(2),
            "nodes": .array([
                .object(["isResolved": .bool(false), "comments": .object(["nodes": .array([comment])])]),
                .object(["isResolved": .bool(true), "comments": .object(["nodes": .array([])])]),
            ]),
        ])
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(updatingNode(try fixture(), ["reviewThreads": threads]))),
            .init("StowReviewRequests", emptySearch),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [], previous: [])
        #expect(result.isComplete)
        let card = try #require(result.snapshots.first)
        #expect(
            card.reviewActivity
                == ReviewActivity(threads: [
                    .init(
                        isResolved: false, lastCommentAuthor: "reviewer",
                        lastCommentAt: Date(timeIntervalSince1970: 1_767_398_400)),
                    .init(isResolved: true, lastCommentAuthor: nil, lastCommentAt: nil),
                ]))
        let list = try #require(await transport.queries.first)
        #expect(
            list.contains(
                "reviewThreads(last:10) { totalCount nodes { isResolved comments(last:1) { nodes { author { login } createdAt } } } }"
            ))
        #expect(!list.contains("body"))
    }

    @Test func moreThanTenThreadsOrAnUnreadableThreadLeavesReviewActivityUnknown() async throws {
        let thread: GraphQLValue = .object(["isResolved": .bool(false), "comments": .object(["nodes": .array([])])])
        let unreadable: GraphQLValue = .object(["comments": .object(["nodes": .array([])])])
        let cases: [GraphQLValue] = [
            .object(["totalCount": .integer(11), "nodes": .array(Array(repeating: thread, count: 10))]),
            .object(["totalCount": .integer(1), "nodes": .array([unreadable])]),
            .object(["totalCount": .integer(1), "nodes": .null]),
            .null,
        ]
        for threads in cases {
            let transport = ScriptedTransport([
                .init("StowViewer", try encoded(updatingNode(try fixture(), ["reviewThreads": threads]))),
                .init("StowReviewRequests", emptySearch),
            ])
            let result = try await GHClient(transport: transport).refresh(pins: [], previous: [])
            #expect(result.isComplete, "Review activity never changes completeness or readiness")
            let card = try #require(result.snapshots.first)
            #expect(card.reviewActivity == nil)
            #expect(card.readinessIsComplete)
        }
    }

    @Test func listsBringTheLatestReviewStatesAndReadThemWithoutChangingTheRequestCount() async throws {
        func states(_ values: [String], total: Int? = nil, commit: String = "head-sha") -> GraphQLValue {
            .object([
                "totalCount": .integer(total ?? values.count),
                "nodes": .array(
                    values.map { .object(["state": .string($0), "commit": .object(["oid": .string(commit)])]) }),
            ])
        }
        let earlier = GraphQLValue.object([
            "totalCount": .integer(2),
            "nodes": .array([
                .object(["state": .string("APPROVED"), "commit": .object(["oid": .string("earlier-sha")])]),
                .object(["state": .string("CHANGES_REQUESTED"), "commit": .object(["oid": .string("earlier-sha")])]),
            ]),
        ])
        let cases: [(GraphQLValue?, String?, [String]?)] = [
            (states(["APPROVED", "COMMENTED"]), "head-sha", ["APPROVED", "COMMENTED"]),
            (states([]), "head-sha", []),
            (states(["APPROVED"], total: 11), "head-sha", nil),
            (.object(["totalCount": .integer(1), "nodes": .array([.object([:])])]), "head-sha", nil),
            (.null, "head-sha", nil),
            (nil, "head-sha", nil),
            // An approval of an earlier commit doesn't count; a request for changes still does.
            (earlier, "head-sha", ["CHANGES_REQUESTED"]),
            (states(["APPROVED"], commit: "earlier-sha"), "head-sha", []),
            (
                .object(["totalCount": .integer(1), "nodes": .array([.object(["state": .string("APPROVED")])])]),
                "head-sha", nil
            ),
            (states(["APPROVED"]), nil, nil),
        ]
        for (reviews, head, expected) in cases {
            var node: [String: GraphQLValue] = [:]
            if let reviews { node["latestOpinionatedReviews"] = reviews }
            if let head { node["headRefOid"] = .string(head) }
            let transport = ScriptedTransport([
                .init("StowViewer", try encoded(updatingNode(try fixture(), node))),
                .init("StowReviewRequests", emptySearch),
            ])
            let result = try await GHClient(transport: transport).refresh(pins: [], previous: [])
            #expect(result.isComplete)
            let card = try #require(result.snapshots.first)
            #expect(card.latestReviewStates == expected)
            #expect(card.readinessIsComplete)
            #expect(await transport.count == 2)
            let list = try #require(await transport.queries.first)
            #expect(list.contains("latestOpinionatedReviews(first:10) { totalCount nodes { state commit { oid } } }"))
            #expect(list.contains("headRefOid"))
        }
    }

    @Test func reviewRequestSearchAsksForTwentyFiveAPageAndFollowsEveryPage() async throws {
        // Twelve pages of 25.
        let pages = 12
        var steps: [ScriptedTransport.Step] = [.init("StowViewer", try encoded(fixture()))]
        for page in 1...pages {
            let next =
                page < pages
                ? #"{"hasNextPage":true,"endCursor":"search-\#(page + 1)"}"#
                : #"{"hasNextPage":false,"endCursor":null}"#
            let response = json(#"{"data":{"search":{"issueCount":300,"nodes":[],"pageInfo":\#(next)}}}"#)
            steps.append(.init("StowReviewRequests", response, cursor: page == 1 ? nil : "search-\(page)"))
        }
        let transport = ScriptedTransport(steps)
        let result = try await GHClient(transport: transport).refresh(pins: [], previous: [])
        #expect(result.isComplete)
        let searches = await transport.queries.filter { $0.contains("StowReviewRequests") }
        #expect(searches.count == pages)
        #expect(searches.allSatisfy { $0.contains("type:ISSUE, first:25,") })
    }

    @Test func aFailedSearchPageKeepsEarlierPagesAndIsIncomplete() async throws {
        let requested = try pullRequest("requested", 5, ["author": .object(["login": .string("synthetic-author")])])
        let first = try encoded(
            .object([
                "data": .object([
                    "search": .object([
                        "issueCount": .integer(30), "nodes": .array([requested]),
                        "pageInfo": .object(["hasNextPage": .bool(true), "endCursor": .string("search-2")]),
                    ])
                ])
            ]))
        let failed = json(
            #"{"data":{"search":null},"errors":[{"type":"INTERNAL","message":"Synthetic search failure"}]}"#, exit: 1)
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", first),
            .init("StowReviewRequests", failed, cursor: "search-2"),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [], previous: [])
        #expect(!result.isComplete)
        #expect(result.snapshots.contains { $0.reference.repository == "requested" })
        #expect(await transport.count == 3)
    }

    @Test func searchCapAndInaccessiblePinnedRequestsAreIncomplete() async throws {
        let search = json(
            #"{"data":{"search":{"issueCount":1001,"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}"#)
        let inaccessible = json(
            #"{"data":{"pr0":null},"errors":[{"type":"NOT_FOUND","message":"Synthetic hidden repository"}]}"#, exit: 1)
        let ref = PullRequestReference(owner: "example", repository: "hidden", number: 10)
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", search),
            .init("StowPinned", inaccessible),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [ref], previous: [])
        #expect(!result.isComplete)
        let snapshot = try #require(result.snapshots.first { $0.id == ref.id })
        #expect(snapshot.isUnavailable && snapshot.isStale && !snapshot.readinessIsComplete)
    }

    /// A `StowPinned` answer with these pull requests as `pr0`, `pr1`, and so on.
    private func pinned(_ pullRequests: [GraphQLValue]) throws -> GraphQLResponse {
        var data: [String: GraphQLValue] = [:]
        for (index, node) in pullRequests.enumerated() { data["pr\(index)"] = .object(["pullRequest": node]) }
        return try encoded(.object(["data": .object(data)]))
    }

    private func search(_ pullRequests: [GraphQLValue]) throws -> GraphQLResponse {
        try encoded(
            .object([
                "data": .object([
                    "search": .object([
                        "issueCount": .integer(pullRequests.count), "nodes": .array(pullRequests),
                        "pageInfo": .object(["hasNextPage": .bool(false), "endCursor": .null]),
                    ])
                ])
            ]))
    }

    @Test func everyKnownCardInTheListsSendsTwoRequests() async throws {
        let authored = PullRequestReference(owner: "example", repository: "fixture", number: 1)
        let requested = PullRequestReference(owner: "example", repository: "requested", number: 5)
        let previous = [
            PullRequestSnapshot(reference: authored, title: "Synthetic fixture"),
            PullRequestSnapshot(reference: requested, title: "Synthetic review request"),
        ]
        let reviewRequest = try pullRequest("requested", 5, ["author": .object(["login": .string("synthetic-author")])])
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", try search([reviewRequest])),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [authored], previous: previous)
        #expect(result.isComplete)
        #expect(Set(result.snapshots.map(\.id)) == [authored.id, requested.id])
        #expect(await transport.count == 2)
    }

    @Test func knownCardMissingFromTheListsIsFetchedAndCanComeBackMerged() async throws {
        let authored = PullRequestReference(owner: "example", repository: "fixture", number: 1)
        let finished = PullRequestReference(owner: "example", repository: "finished", number: 4)
        let previous = [
            PullRequestSnapshot(reference: authored, title: "Synthetic fixture"),
            PullRequestSnapshot(reference: finished, title: "Synthetic finished card", state: "OPEN"),
        ]
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
            .init("StowPinned", try pinned([try pullRequest("finished", 4, ["state": .string("MERGED")])])),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [], previous: previous)
        #expect(result.isComplete)
        let card = try #require(result.snapshots.first { $0.id == finished.id })
        #expect(card.state == "MERGED")
        #expect(card.terminalObservedAt != nil)
        let byID = try #require(await transport.queries.last)
        #expect(byID.contains(#"name:"finished""#))
        #expect(!byID.contains(#"name:"fixture""#))
        #expect(await transport.count == 3)
    }

    @Test func pinMissingFromTheListsIsFetched() async throws {
        let authored = PullRequestReference(owner: "example", repository: "fixture", number: 1)
        let watched = PullRequestReference(owner: "example", repository: "watched", number: 9)
        let other = try pullRequest("watched", 9, ["author": .object(["login": .string("synthetic-author")])])
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
            .init("StowPinned", try pinned([other])),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [authored, watched], previous: [])
        #expect(result.isComplete)
        #expect(Set(result.snapshots.map(\.id)) == [authored.id, watched.id])
        let byID = try #require(await transport.queries.last)
        #expect(byID.contains(#"name:"watched""#))
        #expect(!byID.contains(#"name:"fixture""#))
        #expect(await transport.count == 3)
    }

    @Test func pinFromAListPageWithErrorsIsFetchedByID() async throws {
        let authored = PullRequestReference(owner: "example", repository: "fixture", number: 1)
        var root = try fixture().object
        root["errors"] = .array([
            .object(["type": .string("FORBIDDEN"), "message": .string("Synthetic inaccessible field")])
        ])
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(.object(root), exit: 1)), .init("StowReviewRequests", emptySearch),
            .init("StowPinned", try pinned([try pullRequest("fixture", 1)])),
        ])
        let result = try await GHClient(transport: transport).refresh(pins: [authored], previous: [])
        #expect(!result.isComplete)
        #expect(result.snapshots.map(\.id) == [authored.id])
        let byID = try #require(await transport.queries.last)
        #expect(byID.contains("StowPinned"))
        #expect(byID.contains(#"name:"fixture""#))
        #expect(await transport.count == 3)
    }

    /// Someone else's pull request as the reviewed search returns it, with your latest review and its newest commit.
    private func reviewedPullRequest(
        _ number: Int, review: String? = "2026-01-03T00:00:00Z", commit: String? = "2026-01-04T00:00:00Z"
    )
        throws -> GraphQLValue
    {
        try pullRequest(
            "widgets", number,
            [
                "author": .object(["login": .string("octocat")]),
                "repository": .object(["name": .string("widgets"), "owner": .object(["login": .string("octo-org")])]),
                "viewerLatestReview": review.map { .object(["submittedAt": .string($0)]) } ?? .null,
                "commits": .object([
                    "nodes": .array(commit.map { [.object(["commit": .object(["committedDate": .string($0)])])] } ?? [])
                ]),
            ])
    }

    @Test func theReviewedSearchAddsOneRequestOnlyWhenAsked() async throws {
        let off = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
        ])
        let without = try await GHClient(transport: off).refresh(
            pins: [], previous: [], expectedViewerLogin: nil, includeReviewed: false)
        #expect(without.isComplete)
        #expect(await off.count == 2)
        #expect(await off.queries.allSatisfy { !$0.contains("reviewed-by") })

        let on = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
            .init("StowReviewed", try search([try reviewedPullRequest(7)])),
        ])
        let with = try await GHClient(transport: on).refresh(
            pins: [], previous: [], expectedViewerLogin: nil, includeReviewed: true)
        #expect(with.isComplete)
        #expect(await on.count == 3)
        let queries = await on.queries
        let unchanged = await off.queries
        #expect(Array(queries.prefix(2)) == unchanged, "Other requests are unchanged")
        let reviewed = try #require(queries.last)
        #expect(reviewed.contains(#"search(query:"is:pr is:open reviewed-by:@me -author:@me", type:ISSUE, first:25,"#))
        #expect(
            reviewed.contains(
                "viewerLatestReview { submittedAt } commits(last:1) { nodes { commit { committedDate } } }"))
        #expect(queries.dropLast().allSatisfy { !$0.contains("viewerLatestReview") && !$0.contains("commits(") })
        let card = try #require(with.snapshots.first { $0.reference.repository == "widgets" })
        #expect(card.isReviewedByViewer == true)
        #expect(card.viewerLatestReviewAt == Date(timeIntervalSince1970: 1_767_398_400))
        #expect(card.newestCommitAt == Date(timeIntervalSince1970: 1_767_484_800))
        #expect(card.isUpdatedSinceViewerReview)
        #expect(classify(card) == .init(section: .watching, reason: .watching))
        let authored = try #require(with.snapshots.first { $0.reference.repository == "fixture" })
        #expect(authored.isReviewedByViewer == nil)
    }

    @Test func theReviewedSearchPagesLikeTheReviewRequestSearch() async throws {
        let first = json(
            #"{"data":{"search":{"issueCount":30,"nodes":[],"pageInfo":{"hasNextPage":true,"endCursor":"reviewed-2"}}}}"#
        )
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
            .init("StowReviewed", first),
            .init("StowReviewed", try search([try reviewedPullRequest(7)]), cursor: "reviewed-2"),
        ])
        let result = try await GHClient(transport: transport).refresh(
            pins: [], previous: [], expectedViewerLogin: nil, includeReviewed: true)
        #expect(result.isComplete)
        #expect(result.snapshots.contains { $0.isReviewedByViewer == true })
        #expect(await transport.count == 4)
    }

    @Test func knownReviewedCardsTheSearchReturnsNeedNoRequestOfTheirOwn() async throws {
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
            .init("StowReviewed", try search([try reviewedPullRequest(7)])),
        ])
        let previous = [
            PullRequestSnapshot(
                reference: .init(owner: "octo-org", repository: "widgets", number: 7), title: "Synthetic widget")
        ]
        let result = try await GHClient(transport: transport).refresh(
            pins: [], previous: previous, expectedViewerLogin: nil, includeReviewed: true)
        #expect(result.isComplete)
        #expect(result.snapshots.first { $0.id == previous[0].id }?.isReviewedByViewer == true)
        #expect(await transport.count == 3)
    }

    @Test func aDirectRequestStillWinsOverTheReviewedSearch() async throws {
        let direct = GraphQLValue.object([
            "nodes": .array([
                .object([
                    "requestedReviewer": .object([
                        "__typename": .string("User"), "id": .string("viewer-synthetic"),
                        "login": .string("synthetic-viewer"),
                    ])
                ])
            ]),
            "pageInfo": .object(["hasNextPage": .bool(false), "endCursor": .null]),
        ])
        var requested = try reviewedPullRequest(7).object
        requested["reviewRequests"] = direct
        requested.removeValue(forKey: "viewerLatestReview")
        requested.removeValue(forKey: "commits")
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", try search([.object(requested)])),
            .init("StowReviewed", try search([try reviewedPullRequest(7)])),
        ])
        let result = try await GHClient(transport: transport).refresh(
            pins: [], previous: [], expectedViewerLogin: nil, includeReviewed: true)
        let card = try #require(result.snapshots.first { $0.reference.repository == "widgets" })
        #expect(card.hasDirectReviewRequest == true)
        #expect(card.isReviewedByViewer == true)
        #expect(card.newestCommitAt != nil)
        #expect(classify(card) == .init(section: .needsYou, reason: .reviewRequested))
        #expect(await transport.count == 3)
    }

    @Test func theReviewedSearchNeverChangesReadinessOrWhenTheStateWasObserved() async throws {
        let node = try reviewedPullRequest(7)
        let requests = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", try search([node])),
        ])
        let before = try await GHClient(transport: requests).refresh(pins: [], previous: [])
        let old = try #require(before.snapshots.first { $0.reference.repository == "widgets" })
        #expect(old.isReviewedByViewer == nil)
        let reviewed = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
            .init("StowReviewed", try search([node])),
        ])
        let after = try await GHClient(transport: reviewed).refresh(
            pins: [], previous: before.snapshots, expectedViewerLogin: nil, includeReviewed: true)
        let card = try #require(after.snapshots.first { $0.id == old.id })
        #expect(card.isReviewedByViewer == true)
        #expect(card.readinessIsComplete == old.readinessIsComplete)
        #expect(card.isStale == old.isStale)
        #expect(card.observedStateSince == old.observedStateSince)
    }

    @Test func anUnfinishedReviewedSearchKeepsTheMarkWithoutItsDates() async throws {
        let ref = PullRequestReference(owner: "octo-org", repository: "widgets", number: 7)
        var old = PullRequestSnapshot(reference: ref, title: "Synthetic widget")
        old.isReviewedByViewer = true
        old.viewerLatestReviewAt = Date(timeIntervalSince1970: 1_767_398_400)
        old.newestCommitAt = Date(timeIntervalSince1970: 1_767_484_800)
        let failed = json(
            #"{"data":{"search":null},"errors":[{"type":"INTERNAL","message":"Synthetic search failure"}]}"#, exit: 1)
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
            .init("StowReviewed", failed), .init("StowPinned", try pinned([try reviewedPullRequest(7)])),
        ])
        let result = try await GHClient(transport: transport).refresh(
            pins: [], previous: [old], expectedViewerLogin: nil, includeReviewed: true)
        #expect(!result.isComplete)
        let card = try #require(result.snapshots.first { $0.id == ref.id })
        #expect(card.isReviewedByViewer == true)
        #expect(card.viewerLatestReviewAt == nil && card.newestCommitAt == nil)
        #expect(classify(card).reason == .watching)
        #expect(await transport.count == 4)
    }

    @Test func turningTheReviewedSearchOffDropsReviewedOnlyCardsOnTheNextRefresh() async throws {
        let on = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
            .init("StowReviewed", try search([try reviewedPullRequest(7)])),
        ])
        let first = try await GHClient(transport: on).refresh(
            pins: [], previous: [], expectedViewerLogin: nil, includeReviewed: true)
        let cards = reconcileSnapshots(previous: [], incoming: first.snapshots, pins: [], now: first.fetchedAt)
        #expect(cards.contains { $0.reference.repository == "widgets" })

        // Turned off, the next refresh starts without the reviewed-only card, so no list or by-ID read brings it back.
        let previous = droppingReviewedOnlyCards(cards, pins: [])
        let off = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
        ])
        let next = try await GHClient(transport: off).refresh(
            pins: [], previous: previous, expectedViewerLogin: nil, includeReviewed: false)
        #expect(next.isComplete)
        #expect(await off.count == 2)
        let after = reconcileSnapshots(previous: previous, incoming: next.snapshots, pins: [], now: next.fetchedAt)
        #expect(after.map(\.reference.repository) == ["fixture"])
    }

    @Test func theCoordinatorPassesTheReviewedSearchOn() async throws {
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
            .init("StowReviewed", emptySearch),
        ])
        let coordinator = RefreshCoordinator(client: GHClient(transport: transport))
        let result = try await coordinator.refresh(pins: [], previous: [], includeReviewed: true)
        #expect(result.isComplete)
        #expect(await transport.count == 3)
    }

    @Test func http200RateErrorPreservesPartialDataAndPreventsManualBypass() async throws {
        var root = try fixture().object
        root["errors"] = .array([
            .object(["type": .string("RATE_LIMITED"), "message": .string("Synthetic rate limit")])
        ])
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(.object(root), exit: 1, headers: ["Retry-After": "120"]))
        ])
        let client = GHClient(transport: transport)
        let result = try await client.refresh(pins: [], previous: [])
        #expect(!result.isComplete)
        #expect(result.snapshots.count == 1)
        do {
            _ = try await client.refresh(pins: [], previous: [])
            Issue.record("Backoff was bypassed")
        } catch GitHubError.rateLimited(let until) { #expect(until.timeIntervalSinceNow > 100) }
        do {
            _ = try await client.details(for: .init(owner: "example", repository: "fixture", number: 1))
            Issue.record("Details bypassed backoff")
        } catch GitHubError.rateLimited {}
        #expect(await transport.count == 1)
    }

    @Test func dataWithNoRequestsRemainingSetsNoBackoff() async throws {
        let reset = String(Int(Date.now.timeIntervalSince1970) + 3_000)
        let headers = ["X-RateLimit-Remaining": "0", "X-RateLimit-Used": "5000", "X-RateLimit-Reset": reset]
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture(), headers: headers)), .init("StowReviewRequests", emptySearch),
            .init("StowViewer", try encoded(fixture(), headers: headers)), .init("StowReviewRequests", emptySearch),
        ])
        let client = GHClient(transport: transport)
        let first = try await client.refresh(pins: [], previous: [])
        #expect(first.isComplete)
        #expect(first.warning == nil)
        let second = try await client.refresh(pins: [], previous: [])
        #expect(second.isComplete)
        #expect(await transport.count == 4)
    }

    @Test func forbiddenWithNoRequestsRemainingSetsNoBackoff() async throws {
        let reset = String(Int(Date.now.timeIntervalSince1970) + 3_000)
        let headers = ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": reset]
        let transport = ScriptedTransport([
            .init("StowViewer", json(#"{"message":"Synthetic forbidden"}"#, status: 403, headers: headers, exit: 1)),
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
        ])
        let client = GHClient(transport: transport)
        await #expect(throws: GitHubError.requestFailed) { try await client.refresh(pins: [], previous: []) }
        let next = try await client.refresh(pins: [], previous: [])
        #expect(next.isComplete)
        #expect(await transport.count == 3)
    }

    /// A response GitHub refuses, and how long its back-off lasts.
    struct Refusal: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var status: Int
        var body: String
        var remaining: String? = nil
        var resetIn: TimeInterval? = nil
        var retryAfter: String? = nil
        var backoff: TimeInterval
    }

    static let refusals: [Refusal] = {
        let secondary = #"{"message":"You have exceeded a secondary rate limit."}"#
        return [
            .init(
                testDescription: "429 with none remaining", status: 429, body: "{}", remaining: "0", resetIn: 1_800,
                backoff: 1_800),
            .init(
                testDescription: "429 with retry-after", status: 429, body: "{}", resetIn: 3_000, retryAfter: "300",
                backoff: 300),
            .init(
                testDescription: "403 with retry-after", status: 403, body: #"{"message":"Synthetic forbidden"}"#,
                retryAfter: "300", backoff: 300),
            .init(
                testDescription: "secondary limit with retry-after", status: 403, body: secondary, remaining: "4000",
                resetIn: 3_000, retryAfter: "60", backoff: 60),
            .init(
                testDescription: "secondary limit without retry-after", status: 403, body: secondary, remaining: "4000",
                resetIn: 3_000, backoff: 60),
            .init(
                testDescription: "rate-limit error with none remaining", status: 200,
                body: #"{"data":null,"errors":[{"type":"RATE_LIMIT","message":"Synthetic limit"}]}"#, remaining: "0",
                resetIn: 1_800, backoff: 1_800),
        ]
    }()

    @Test(arguments: GitHubTests.refusals) func refusalBacksOffUntilGitHubsTime(_ refusal: Refusal) async throws {
        var headers: [String: String] = [:]
        if let remaining = refusal.remaining { headers["X-RateLimit-Remaining"] = remaining }
        if let resetIn = refusal.resetIn {
            headers["X-RateLimit-Reset"] = String(Int(Date.now.timeIntervalSince1970 + resetIn))
        }
        if let retryAfter = refusal.retryAfter { headers["Retry-After"] = retryAfter }
        let transport = ScriptedTransport([
            .init("StowViewer", json(refusal.body, status: refusal.status, headers: headers, exit: 1))
        ])
        let client = GHClient(transport: transport)
        for _ in 0..<2 {
            do {
                _ = try await client.refresh(pins: [], previous: [])
                Issue.record("The refusal set no backoff")
            } catch GitHubError.rateLimited(let until) {
                #expect(abs(until.timeIntervalSinceNow - refusal.backoff) < 5)
            }
        }
        #expect(await transport.count == 1)
    }

    @Test func lazyDetailsPaginateAllConnectionsAndPickNewestComment() async throws {
        let checks1 = json(
            #"{"data":{"repository":{"pullRequest":{"statusCheckRollup":{"contexts":{"nodes":[{"__typename":"CheckRun","name":"Build","status":"COMPLETED","conclusion":"SUCCESS","detailsUrl":"https://example.com/build"}],"pageInfo":{"hasNextPage":true,"endCursor":"checks-2"}}}}}}}"#
        )
        let checks2 = json(
            #"{"data":{"repository":{"pullRequest":{"statusCheckRollup":{"contexts":{"nodes":[{"__typename":"StatusContext","context":"Legacy","state":"SUCCESS","targetUrl":"https://example.com/status"}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}}"#
        )
        let reviews1 = json(
            #"{"data":{"repository":{"pullRequest":{"latestReviews":{"nodes":[{"author":{"login":"reviewer"},"state":"APPROVED"}],"pageInfo":{"hasNextPage":true,"endCursor":"reviews-2"}},"commits":{"nodes":[{"commit":{"messageHeadline":"Older synthetic commit","committedDate":"2026-01-01T00:00:00Z"}},{"commit":{"messageHeadline":"Newest synthetic commit","committedDate":"2026-01-02T00:00:00Z"}}]}}}}}"#
        )
        let reviews2 = json(
            #"{"data":{"repository":{"pullRequest":{"latestReviews":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}"#
        )
        let threads1 = json(
            #"{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[{"isResolved":false,"comments":{"nodes":[{"body":"Older synthetic comment","createdAt":"2026-01-01T00:00:00Z","author":{"login":"older"}}]}}],"pageInfo":{"hasNextPage":true,"endCursor":"threads-2"}}}}}}"#
        )
        let threads2 = json(
            #"{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[{"isResolved":true,"comments":{"nodes":[{"body":"Newest synthetic comment","createdAt":"2026-01-02T00:00:00Z","author":{"login":"newer"}}]}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}"#
        )
        let transport = ScriptedTransport([
            .init("contexts", checks1), .init("contexts", checks2, cursor: "checks-2"),
            .init("latestReviews", reviews1), .init("latestReviews", reviews2, cursor: "reviews-2"),
            .init("reviewThreads", threads1), .init("reviewThreads", threads2, cursor: "threads-2"),
        ])
        let details = try await GHClient(transport: transport).details(
            for: .init(owner: "example", repository: "fixture", number: 1))
        #expect(details.isComplete)
        #expect(details.checks.count == 2)
        #expect(details.reviews.count == 1)
        #expect(details.unresolvedThreadCount == 1)
        #expect(details.latestComment == "Newest synthetic comment")
        #expect(details.latestCommentAuthor == "newer")
        #expect(details.latestCommentAt == Date(timeIntervalSince1970: 1_767_312_000))
        // Commits come with the first reviews page, newest first, and need no request of their own.
        #expect(details.commits?.map(\.headline) == ["Newest synthetic commit", "Older synthetic commit"])
        #expect(await transport.count == 6)
    }

    @Test func onlyTheFirstReviewsPageAsksForCommits() async throws {
        let reviews1 = json(
            #"{"data":{"repository":{"pullRequest":{"latestReviews":{"nodes":[],"pageInfo":{"hasNextPage":true,"endCursor":"reviews-2"}},"commits":{"nodes":[]}}}}}"#
        )
        let reviews2 = json(
            #"{"data":{"repository":{"pullRequest":{"latestReviews":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}"#
        )
        let threads = json(
            #"{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}"#
        )
        let transport = ScriptedTransport([
            .init("contexts", json(#"{"data":{"repository":{"pullRequest":{"statusCheckRollup":null}}}}"#)),
            .init("latestReviews", reviews1), .init("latestReviews", reviews2, cursor: "reviews-2"),
            .init("reviewThreads", threads),
        ])
        _ = try await GHClient(transport: transport).details(
            for: .init(owner: "example", repository: "fixture", number: 1))
        let reviewPages = await transport.queries.filter { $0.contains("latestReviews") }
        #expect(reviewPages.count == 2)
        #expect(reviewPages.first?.contains("commits(last:3)") == true)
        #expect(reviewPages.last?.contains("commits") == false)
    }

    @Test func lazyDetailsBoundPagesItemsNamesAndLinks() async throws {
        func checkRun(_ name: String, _ conclusion: String, url: String = "https://example.com/check") -> GraphQLValue {
            .object([
                "__typename": .string("CheckRun"), "name": .string(name), "status": .string("COMPLETED"),
                "conclusion": .string(conclusion), "detailsUrl": .string(url),
            ])
        }
        func page(_ connection: String, _ nodes: [GraphQLValue], next: String?) -> GraphQLValue {
            let body: GraphQLValue = .object([
                "nodes": .array(nodes),
                "pageInfo": .object(["hasNextPage": .bool(next != nil), "endCursor": next.map(GraphQLValue.string) ?? .null]),
            ])
            let pullRequest: GraphQLValue =
                connection == "contexts"
                ? .object(["statusCheckRollup": .object(["contexts": body])]) : .object([connection: body])
            return .object(["data": .object(["repository": .object(["pullRequest": pullRequest])])])
        }
        let passing = (0..<100).map { checkRun("Synthetic check \($0)", "SUCCESS") }
        let failing = checkRun(
            String(repeating: "n", count: 500), "FAILURE",
            url: "https://example.com/" + String(repeating: "u", count: 3_000))
        let transport = ScriptedTransport([
            .init("contexts", try encoded(page("contexts", passing, next: "checks-2"))),
            .init(
                "contexts", try encoded(page("contexts", Array(passing.dropLast()) + [failing], next: "checks-3")),
                cursor: "checks-2"),
            .init(
                "contexts", try encoded(page("contexts", [checkRun("Late", "SUCCESS")], next: "checks-4")),
                cursor: "checks-3"),
            // A fourth page of checks must not be requested.
            .init("latestReviews", try encoded(page("latestReviews", [], next: nil))),
            .init("reviewThreads", try encoded(page("reviewThreads", [], next: nil))),
        ])
        let details = try await GHClient(transport: transport).details(
            for: .init(owner: "example", repository: "fixture", number: 1))
        #expect(await transport.count == 5)
        #expect(!details.isComplete)
        #expect(details.checks.count == GHClient.maxDetailItems)
        let first = try #require(details.checks.first)
        #expect(first.state == "FAILURE", "A failing check must survive the cut")
        #expect(first.name.count == 200)
        #expect(first.url == nil, "Oversized links are dropped")
        #expect(details.checks.dropFirst().allSatisfy { $0.url?.absoluteString == "https://example.com/check" })
    }

    @Test func cutDetailsKeepFailingRunningAndUnknownChecksFirst() async throws {
        func checkRun(_ name: String, status: String = "COMPLETED", conclusion: String?) -> GraphQLValue {
            .object([
                "__typename": .string("CheckRun"), "name": .string(name), "status": .string(status),
                "conclusion": conclusion.map(GraphQLValue.string) ?? .null,
            ])
        }
        let quiet =
            [checkRun("Neutral", conclusion: "NEUTRAL"), checkRun("Skipped", conclusion: "SKIPPED")]
            + (0..<98).map { checkRun("Passed \($0)", conclusion: "SUCCESS") }
        let attention = [
            checkRun("Failed", conclusion: "FAILURE"), checkRun("Running", status: "IN_PROGRESS", conclusion: nil),
            checkRun("Stale", conclusion: "STALE"),
        ]
        let contexts: GraphQLValue = .object([
            "nodes": .array(quiet + attention),
            "pageInfo": .object(["hasNextPage": .bool(false), "endCursor": .null]),
        ])
        func page(_ connection: String, _ body: GraphQLValue) -> GraphQLValue {
            let pullRequest: GraphQLValue =
                connection == "contexts"
                ? .object(["statusCheckRollup": .object(["contexts": body])]) : .object([connection: body])
            return .object(["data": .object(["repository": .object(["pullRequest": pullRequest])])])
        }
        let empty: GraphQLValue = .object([
            "nodes": .array([]), "pageInfo": .object(["hasNextPage": .bool(false), "endCursor": .null]),
        ])
        let transport = ScriptedTransport([
            .init("contexts", try encoded(page("contexts", contexts))),
            .init("latestReviews", try encoded(page("latestReviews", empty))),
            .init("reviewThreads", try encoded(page("reviewThreads", empty))),
        ])
        let details = try await GHClient(transport: transport).details(
            for: .init(owner: "example", repository: "fixture", number: 1))
        #expect(details.checks.count == GHClient.maxDetailItems)
        #expect(!details.isComplete)
        #expect(details.checks.prefix(5).map(\.name) == ["Failed", "Running", "Stale", "Neutral", "Skipped"])
        #expect(details.checks.dropFirst(5).allSatisfy { $0.state == "SUCCESS" })
    }

    @Test func onlyPrivateRegularExecutablesNamedGHAreLaunched() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("StowGHPathTests-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: root) }
        func file(_ relative: String, mode: Int) throws -> String {
            let url = root.appendingPathComponent(relative)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\n".utf8).write(to: url)
            try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
            return url.path
        }
        func link(_ relative: String, to target: String) throws -> String {
            let url = root.appendingPathComponent(relative)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.createSymbolicLink(atPath: url.path, withDestinationPath: target)
            return url.path
        }
        let valid = try file("Cellar/gh/bin/gh", mode: 0o755)
        #expect(GHClient.isUsableExecutable(atPath: valid))
        #expect(GHClient.discoverExecutable(preferredPath: valid)?.path == valid)
        #expect(GHClient.isUsableExecutable(atPath: try link("bin/gh", to: valid)))

        let otherName = try file("named/sh", mode: 0o755)
        let groupWritable = try file("group/gh", mode: 0o775)
        let worldWritable = try file("world/gh", mode: 0o757)
        let notExecutable = try file("plain/gh", mode: 0o644)
        let setuid = try file("setuid/gh", mode: 0o4755)
        let setgid = try file("setgid/gh", mode: 0o2755)
        for (path, bit) in [(setuid, S_ISUID), (setgid, S_ISGID)] {
            let mode = try #require(manager.attributesOfItem(atPath: path)[.posixPermissions] as? Int)
            try #require(mode & Int(bit) != 0, "The file system kept the mode bit")
        }
        let disguisedShell = try link("disguised/gh", to: otherName)
        let directory = root.appendingPathComponent("folder/gh").path
        try manager.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let modes = [groupWritable, worldWritable, notExecutable, setuid, setgid]
        for rejected in [otherName, disguisedShell, directory, "gh"] + modes {
            #expect(!GHClient.isUsableExecutable(atPath: rejected), "\(rejected) must not be launched")
            #expect(GHClient.discoverExecutable(preferredPath: rejected)?.path != rejected)
        }
    }

    @Test func ghInsideTheDataFolderIsRefused() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("StowGHFolderTests-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: root) }
        let data = root.appendingPathComponent("data")
        func gh(_ relative: String) throws -> String {
            let url = root.appendingPathComponent(relative)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\n".utf8).write(to: url)
            try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url.path
        }
        func link(_ relative: String, to target: String) throws -> String {
            let url = root.appendingPathComponent(relative)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.createSymbolicLink(atPath: url.path, withDestinationPath: target)
            return url.path
        }
        let inside = try gh("data/profiles/bin/gh")
        let outside = try gh("tools/bin/gh")
        let dataLink = try link("data-link", to: data.path)
        #expect(GHClient.isUsableExecutable(atPath: inside))
        #expect(GHClient.isUsableExecutable(atPath: outside, excluding: data))
        #expect(GHClient.discoverExecutable(preferredPath: outside, excluding: data)?.path == outside)
        let real = try #require(realpath(inside, nil))
        defer { free(real) }
        // Other spellings of the same file: a different case, where the volume ignores it, and the firmlinked path.
        let upper = root.appendingPathComponent("DATA/profiles/bin/gh").path
        let firmlinked = "/System/Volumes/Data" + String(cString: real)
        let spellings = (manager.fileExists(atPath: upper) ? [upper] : []) + [firmlinked]
        let links = [try link("data/gh", to: outside), try link("elsewhere/gh", to: inside)]
        let refused = [inside, dataLink + "/profiles/bin/gh"] + links + spellings
        for path in refused {
            #expect(GHClient.isUsableExecutable(atPath: path))
            #expect(!GHClient.isUsableExecutable(atPath: path, excluding: data), "\(path) is in the data folder")
            #expect(!GHClient.isUsableExecutable(atPath: path, excluding: URL(fileURLWithPath: dataLink)))
            #expect(GHClient.discoverExecutable(preferredPath: path, excluding: data)?.path != path)
        }
        // A data folder that can't be checked refuses every gh.
        let locked = root.appendingPathComponent("locked")
        try manager.createDirectory(at: locked.appendingPathComponent("data"), withIntermediateDirectories: true)
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        for folder in [root.appendingPathComponent("missing"), locked.appendingPathComponent("data")] {
            #expect(!GHClient.isUsableExecutable(atPath: outside, excluding: folder), "\(folder.path) can't be checked")
        }
    }

    @Test(.timeLimit(.minutes(1))) func unusableGHIsNeverLaunched() async throws {
        let gh = try fakeGH(#"touch "$0.ran""#)
        let folder = gh.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        let client = GHClient(executableURL: gh)
        try FileManager.default.setAttributes([.posixPermissions: 0o775], ofItemAtPath: gh.path)
        await #expect(throws: GitHubError.executableNotFound) { try await client.refresh(pins: [], previous: []) }
        await #expect(throws: GitHubError.executableNotFound) {
            try await GHClient(executableURL: gh).refresh(pins: [], previous: [])
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gh.path)
        await #expect(throws: GitHubError.executableNotFound) {
            try await GHClient(executableURL: gh, excluding: folder).refresh(pins: [], previous: [])
        }
        #expect(!FileManager.default.fileExists(atPath: gh.appendingPathExtension("ran").path))
    }

    @Test func inaccessibleDetailsAndUnsupportedHostsAreSafeErrors() async throws {
        let transport = ScriptedTransport([.init("StowDetails", json(#"{"data":{"repository":null}}"#))])
        let client = GHClient(transport: transport)
        await #expect(throws: GitHubError.unavailable) {
            try await client.details(for: .init(owner: "example", repository: "hidden", number: 1))
        }
        await #expect(throws: GitHubError.unsupportedHost) {
            try await client.details(for: .init(host: "example.com", owner: "example", repository: "hidden", number: 1))
        }
    }

    @Test func accountMismatchStopsAfterFirstResponse() async throws {
        let transport = ScriptedTransport([.init("StowViewer", try encoded(fixture()))])
        await #expect(throws: GitHubError.accountMismatch(actualLogin: "synthetic-viewer")) {
            try await GHClient(transport: transport).refresh(
                pins: [], previous: [], expectedViewerLogin: "old-account")
        }
        #expect(await transport.count == 1)
    }

    @Test func accountMatchIgnoresCase() async throws {
        let transport = ScriptedTransport([
            .init("StowViewer", try encoded(fixture())), .init("StowReviewRequests", emptySearch),
        ])
        let result = try await GHClient(transport: transport).refresh(
            pins: [], previous: [], expectedViewerLogin: "Synthetic-Viewer")
        #expect(result.viewerLogin == "synthetic-viewer")
    }

    @Test(.timeLimit(.minutes(1))) func coordinatorFollowsUpWhenPinsChangeDuringFlight() async throws {
        let client = GatedClient()
        let coordinator = RefreshCoordinator(client: client)
        let first = Task { try await coordinator.refresh(pins: [], previous: []) }
        try await client.waitUntilCalled()
        let pin = PullRequestReference(owner: "example", repository: "new-pin", number: 10)
        let second = await coordinator.startRefresh(pins: [pin])
        await coordinator.settle()
        await client.open()
        _ = try await first.value
        _ = try await second.value
        #expect(await client.count == 2)
        #expect(await client.receivedPins == [[], [pin]])
    }

    @Test(.timeLimit(.minutes(1))) func coalescesOverlappingRefreshes() async throws {
        let client = GatedClient()
        let coordinator = RefreshCoordinator(client: client)
        let firstTask = Task { try await coordinator.refresh(pins: [], previous: []) }
        try await client.waitUntilCalled()
        let secondTask = await coordinator.startRefresh(pins: [])
        await coordinator.settle()
        await client.open()
        let first = try await firstTask.value
        let second = try await secondTask.value
        #expect(first.viewerLogin == second.viewerLogin)
        #expect(await client.count == 1)
    }

    @Test(.timeLimit(.minutes(1))) func cancelStopsAnInFlightRefresh() async throws {
        let client = GatedClient()
        let coordinator = RefreshCoordinator(client: client)
        let task = Task { try await coordinator.refresh(pins: [], previous: []) }
        // Only the coordinator's flight calls the client, so the flight exists once the client is called.
        try await client.waitUntilCalled()
        await coordinator.cancel()
        // A refresh that cancel() missed would wait on the gate forever; opening it makes that fail instead of hang.
        await client.open()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

/// A synthetic `gh` shell script in a new temporary folder. One that answers reads its input first, as `gh` does.
private func fakeGH(_ body: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("StowFakeGH-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("gh")
    try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

/// The process IDs a fake `gh` wrote to `gh.children`, one per line.
private func children(of gh: URL) -> [pid_t] {
    let text = (try? String(contentsOf: gh.appendingPathExtension("children"), encoding: .utf8)) ?? ""
    return text.split(whereSeparator: \.isNewline).compactMap { pid_t($0) }
}

/// Kills the children a fake `gh` recorded that are still alive and removes its folder.
private func cleanUp(_ gh: URL) {
    for pid in children(of: gh) where kill(pid, 0) == 0 { kill(pid, SIGKILL) }
    try? FileManager.default.removeItem(at: gh.deletingLastPathComponent())
}

/// Whether `condition` holds within 30 seconds.
private func eventually(_ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(30)
    while !condition() {
        guard ContinuousClock.now < deadline else { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

/// The number of pipes this process has open.
private func openPipes() -> Int {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd")) ?? []
    return names.compactMap { Int32($0) }.filter { fd in
        var info = stat()
        return fstat(fd, &info) == 0 && info.st_mode & S_IFMT == S_IFIFO
    }.count
}

/// Launches synthetic `gh` scripts, one test at a time.
@Suite("StowGitHub process tests", .serialized)
struct GHProcessTests {
    private func request(_ gh: URL, timeout: TimeInterval, query: String = "{}") async throws -> GraphQLResponse {
        try await GHProcessTransport(executableURL: gh, timeout: timeout).execute(query: query, variables: [:])
    }

    @Test(.timeLimit(.minutes(1))) func ghExitingWithoutReadingFailsTheRequest() async throws {
        let gh = try fakeGH(#"printf 'HTTP/2.0 200 OK\r\n\r\n{"data":{}}'"#)
        defer { cleanUp(gh) }
        // More input than a pipe holds.
        let query = String(repeating: "#", count: 1 << 20)
        await #expect(throws: GitHubError.requestFailed) { try await request(gh, timeout: 30, query: query) }
    }

    @Test(.timeLimit(.minutes(1))) func theCheckedFileIsLaunchedRatherThanTheLink() async throws {
        let gh = try fakeGH(#"cat >/dev/null; printf 'HTTP/2.0 200 OK\r\n\r\n%s' "$0""#)
        defer { cleanUp(gh) }
        let link = gh.deletingLastPathComponent().appendingPathComponent("bin/gh")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: gh)
        let response = try await request(link, timeout: 30)
        #expect(String(decoding: response.body, as: UTF8.self) == gh.resolvingSymlinksInPath().path)
    }

    @Test(.timeLimit(.minutes(1))) func timedOutRequestLeavesNoChildAlive() async throws {
        // The child ignores SIGTERM.
        let gh = try fakeGH(#"(trap '' TERM; exec sleep 120) & echo $! > "$0.children"; sleep 120"#)
        defer { cleanUp(gh) }
        await #expect(throws: GitHubError.timedOut) { try await request(gh, timeout: 5) }
        let pids = children(of: gh)
        #expect(!pids.isEmpty)
        #expect(await eventually { pids.allSatisfy { kill($0, 0) == -1 } })
    }

    @Test(.timeLimit(.minutes(1))) func childLeftBehindIsLeftAloneWhenGHExits() async throws {
        // The child holds gh's output open past the deadline.
        let gh = try fakeGH(
            #"sleep 120 & echo $! > "$0.children"; cat >/dev/null; printf 'HTTP/2.0 200 OK\r\n\r\n{"data":{}}'"#)
        defer { cleanUp(gh) }
        let response = try await request(gh, timeout: 30)
        #expect(response.body == Data(#"{"data":{}}"#.utf8))
        let pids = children(of: gh)
        #expect(!pids.isEmpty)
        try await Task.sleep(for: .seconds(2))
        #expect(pids.allSatisfy { kill($0, 0) == 0 }, "Nothing is signaled once gh has exited")
    }

    @Test(.timeLimit(.minutes(1))) func outputHeldOutsideTheGroupStillReturnsTheResponse() async throws {
        // gh answers and exits once its child has left the process group, still holding the output open.
        let gh = try fakeGH(
            #"""
            perl -MPOSIX -e 'POSIX::setsid(); open(my $f, ">", $ARGV[0]); print $f "$$\n"; close($f); sleep 120' \
              "$0.children" &
            while [ ! -s "$0.children" ]; do sleep 0.01; done
            cat >/dev/null
            printf 'HTTP/2.0 200 OK\r\n\r\n{"data":{}}'
            """#)
        defer { cleanUp(gh) }
        let response = try await request(gh, timeout: 30)
        #expect(response.body == Data(#"{"data":{}}"#.utf8))
        #expect(response.exitCode == 0)
    }

    @Test(.timeLimit(.minutes(1))) func ordinaryRequestsLeaveGHsOtherChildrenAlone() async throws {
        // Each child holds none of gh's pipes.
        let gh = try fakeGH(
            #"""
            sleep 120 </dev/null >/dev/null 2>&1 & echo $! >> "$0.children"; cat >/dev/null
            printf 'HTTP/2.0 200 OK\r\n\r\n{}'
            """#)
        defer { cleanUp(gh) }
        for _ in 0..<20 { _ = try await request(gh, timeout: 30) }
        try await Task.sleep(for: .milliseconds(300))
        let pids = children(of: gh)
        #expect(pids.count == 20)
        #expect(pids.allSatisfy { kill($0, 0) == 0 }, "A request whose pipes closed never signals gh's group")
    }

    @Test(.timeLimit(.minutes(1))) func cancelReturnsBeforeTheDeadline() async throws {
        // gh keeps running with a child that has left the process group, holding the output open.
        let gh = try fakeGH(
            #"""
            perl -MPOSIX -e 'POSIX::setsid(); open(my $f, ">", $ARGV[0]); print $f "$$\n"; close($f); sleep 120' \
              "$0.children" &
            while [ ! -s "$0.children" ]; do sleep 0.01; done
            sleep 120
            """#)
        defer { cleanUp(gh) }
        let pending = Task { try await request(gh, timeout: 30) }
        try #require(await eventually { !children(of: gh).isEmpty })
        pending.cancel()
        await #expect(throws: CancellationError.self) { try await pending.value }
    }

    @Test(.timeLimit(.minutes(1))) func onlyGHsProcessGroupIsSignaled() async throws {
        // gh joins this process's group, so no group has gh's process ID.
        let gh = try fakeGH(
            #"""
            exec perl -e 'setpgrp(0, getpgrp(getppid())) or die;
              open(my $f, ">", $ARGV[0]); print $f "$$\n"; close($f); sleep 120' "$0.children"
            """#)
        defer { cleanUp(gh) }
        let pending = Task { try await request(gh, timeout: 30) }
        try #require(await eventually { !children(of: gh).isEmpty })
        pending.cancel()
        await #expect(throws: CancellationError.self) { try await pending.value }
        try await Task.sleep(for: .seconds(1))
        #expect(children(of: gh).allSatisfy { kill($0, 0) == 0 }, "gh's process ID alone is never signaled")
    }

    @Test(.timeLimit(.minutes(1))) func childrenInTheirOwnSessionPinNothing() async throws {
        // Each launch waits with a child that has left gh's process group, holding the output open.
        let gh = try fakeGH(
            #"""
            perl -MPOSIX -e 'POSIX::setsid(); open(my $f, ">", $ARGV[0]); print $f "$$\n"; close($f); sleep 120' \
              "$0.$$" &
            while [ ! -s "$0.$$" ]; do sleep 0.01; done
            cat "$0.$$" >> "$0.children"
            sleep 120
            """#)
        defer { cleanUp(gh) }
        let requests = 10
        let pipes = openPipes()
        // Each request ends at its deadline, well before the children do.
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<requests {
                group.addTask { await #expect(throws: GitHubError.timedOut) { try await request(gh, timeout: 10) } }
            }
        }
        #expect(children(of: gh).count == requests)
        // Each request read two pipes.
        #expect(await eventually { openPipes() - pipes < requests }, "Every pipe is closed once its request ends")
        let big = try fakeGH(
            #"""
            cat >/dev/null
            printf 'HTTP/2.0 200 OK\r\n\r\n{"data":"'; head -c 200000 /dev/zero | tr '\0' a; printf '"}'
            """#)
        defer { cleanUp(big) }
        let response = try await request(big, timeout: 30)
        #expect(response.body.count == 200_000 + #"{"data":""}"#.utf8.count)
    }
}

extension RefreshCoordinator {
    /// Starts a refresh from the coordinator's own isolation, so it's queued here ahead of any later call.
    fileprivate func startRefresh(pins: [PullRequestReference]) -> Task<GitHubRefreshResult, any Error> {
        Task { try await refresh(pins: pins, previous: []) }
    }

    /// Returns after the jobs queued before it: the coordinator runs equal-priority jobs in the order they're queued,
    /// so a refresh from `startRefresh` has joined the flight by then.
    fileprivate func settle() {}
}

/// Holds each refresh until the test opens the gate or the refresh is cancelled. A fixed delay let a slow runner
/// finish a refresh before the test could overlap or cancel it.
private actor GatedClient: GitHubClient {
    private(set) var count = 0
    private(set) var receivedPins: [[PullRequestReference]] = []
    private var isOpen = false

    func open() { isOpen = true }

    func waitUntilCalled() async throws {
        while count == 0 { try await Task.sleep(for: .milliseconds(1)) }
    }

    func refresh(pins: [PullRequestReference], previous: [PullRequestSnapshot], expectedViewerLogin: String?)
        async throws -> GitHubRefreshResult
    {
        count += 1
        receivedPins.append(pins)
        while !isOpen { try await Task.sleep(for: .milliseconds(1)) }
        try Task.checkCancellation()
        return .init(viewerLogin: "synthetic-viewer", snapshots: [])
    }
    func details(for reference: PullRequestReference) async throws -> PullRequestDetails { .init() }
}
