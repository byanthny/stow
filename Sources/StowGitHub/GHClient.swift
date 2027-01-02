import Darwin
import Foundation
import StowCore

public protocol GitHubClient: Sendable {
    func refresh(pins: [PullRequestReference], previous: [PullRequestSnapshot], expectedViewerLogin: String?)
        async throws -> GitHubRefreshResult
    /// `includeReviewed` adds the search for open pull requests you reviewed.
    func refresh(
        pins: [PullRequestReference], previous: [PullRequestSnapshot], expectedViewerLogin: String?,
        includeReviewed: Bool
    ) async throws -> GitHubRefreshResult
    func details(for reference: PullRequestReference) async throws -> PullRequestDetails
    /// Throws `accountMismatch` when GitHub answers as another login.
    func details(for reference: PullRequestReference, expectedViewerLogin: String?) async throws -> PullRequestDetails
}

extension GitHubClient {
    public func refresh(pins: [PullRequestReference], previous: [PullRequestSnapshot]) async throws
        -> GitHubRefreshResult
    {
        try await refresh(pins: pins, previous: previous, expectedViewerLogin: nil)
    }

    /// A client without the reviewed search refreshes as it always does.
    public func refresh(
        pins: [PullRequestReference], previous: [PullRequestSnapshot], expectedViewerLogin: String?,
        includeReviewed: Bool
    ) async throws -> GitHubRefreshResult {
        try await refresh(pins: pins, previous: previous, expectedViewerLogin: expectedViewerLogin)
    }

    /// A client that can't check the login fetches as it always does.
    public func details(for reference: PullRequestReference, expectedViewerLogin: String?) async throws
        -> PullRequestDetails
    {
        try await details(for: reference)
    }
}

extension GHClient {
    public func details(for reference: PullRequestReference) async throws -> PullRequestDetails {
        try await details(for: reference, expectedViewerLogin: nil)
    }

    public func details(for reference: PullRequestReference, expectedViewerLogin: String?) async throws
        -> PullRequestDetails
    {
        guard reference.host.lowercased() == "github.com" else { throw GitHubError.unsupportedHost }
        let selectors: [String: String] = [
            "contexts":
                "statusCheckRollup { contexts(first:100, after:$cursor) { nodes { __typename ... on CheckRun { name conclusion status detailsUrl } ... on StatusContext { context state targetUrl } } \(Self.pageInfo) } }",
            "latestReviews":
                "latestReviews(first:100, after:$cursor) { nodes { author { login } state } \(Self.pageInfo) }",
            "reviewThreads":
                "reviewThreads(first:100, after:$cursor) { nodes { isResolved comments(last:1) { nodes { body createdAt author { login } } } } \(Self.pageInfo) }",
        ]
        var checks: [CheckSummary] = []
        var reviews: [ReviewSummary] = []
        var unresolved = 0
        var complete = true
        var threadsKnown = false
        var successfulPages = 0
        var firstFailure: (any Error)?
        var newestComment: (date: Date, body: String, author: String?)?
        var commits: [CommitSummary]?
        // Fetch each connection independently so a failed or large connection cannot hide the others.
        for name in ["contexts", "latestReviews", "reviewThreads"] {
            guard let selection = selectors[name] else { continue }
            var cursor: String?
            var seen = Set<String>()
            var pages = 0
            var connectionComplete = true
            do {
                repeat {
                    // The first reviews page also carries the last three commits.
                    let fields =
                        name == "latestReviews" && pages == 0 ? "\(selection) \(Self.recentCommits)" : selection
                    let page = try await request(
                        """
                        query StowDetails($owner:String!,$repository:String!,$number:Int!,$cursor:String) {
                          repository(owner:$owner,name:$repository) { pullRequest(number:$number) { \(fields) } }
                          \(Self.viewerLogin)
                        }
                        """,
                        [
                            "owner": .string(reference.owner), "repository": .string(reference.repository),
                            "number": .integer(reference.number), "cursor": cursor.map(GraphQLValue.string) ?? .null,
                        ], as: expectedViewerLogin)
                    let pr = page.data["repository"]["pullRequest"]
                    if pr.isNull { throw GitHubError.unavailable }
                    successfulPages += 1
                    complete = complete && !page.hasErrors
                    connectionComplete = connectionComplete && !page.hasErrors
                    if name == "contexts", pr.object.keys.contains("statusCheckRollup"), pr["statusCheckRollup"].isNull
                    {
                        break
                    }
                    let connection = name == "contexts" ? pr["statusCheckRollup"]["contexts"] : pr[name]
                    if !Self.validConnection(connection) {
                        complete = false
                        connectionComplete = false
                        break
                    }
                    if name == "reviewThreads" { threadsKnown = true }
                    if name == "latestReviews", pages == 0, case .array = pr["commits"]["nodes"] {
                        commits = pr["commits"]["nodes"].array.reversed().compactMap { node in
                            node["commit"]["messageHeadline"].string.map {
                                CommitSummary(
                                    headline: Self.displayName($0),
                                    committedAt: node["commit"]["committedDate"].string.flatMap(Self.date))
                            }
                        }
                    }
                    for node in connection["nodes"].array {
                        switch name {
                        case "contexts":
                            if node["__typename"].string == "CheckRun", let checkName = node["name"].string {
                                let state = node["conclusion"].string ?? node["status"].string ?? "UNKNOWN"
                                checks.append(
                                    .init(
                                        name: Self.displayName(checkName), state: state,
                                        url: Self.safeURL(node["detailsUrl"].string)))
                                if state == "UNKNOWN" { complete = false }
                            } else if node["__typename"].string == "StatusContext",
                                let checkName = node["context"].string
                            {
                                checks.append(
                                    .init(
                                        name: Self.displayName(checkName), state: node["state"].string ?? "UNKNOWN",
                                        url: Self.safeURL(node["targetUrl"].string)))
                                if node["state"].string == nil { complete = false }
                            } else {
                                complete = false
                            }
                        case "latestReviews":
                            reviews.append(
                                .init(
                                    author: Self.displayName(node["author"]["login"].string ?? "Deleted user"),
                                    state: node["state"].string ?? "UNKNOWN"))
                            if node["state"].string == nil { complete = false }
                        default:
                            if let resolved = node["isResolved"].bool {
                                if !resolved { unresolved += 1 }
                            } else {
                                complete = false
                                connectionComplete = false
                            }
                            guard case .array = node["comments"]["nodes"] else {
                                complete = false
                                connectionComplete = false
                                continue
                            }
                            for comment in node["comments"]["nodes"].array {
                                if let body = comment["body"].string,
                                    let date = comment["createdAt"].string.flatMap(Self.date),
                                    newestComment == nil || date > newestComment!.date
                                {
                                    newestComment = (date, String(body.prefix(500)), comment["author"]["login"].string)
                                }
                            }
                        }
                    }
                    pages += 1
                    if connection["pageInfo"]["hasNextPage"].bool != true { break }
                    // Details are display-only; a few pages bound process launches for very large PRs.
                    guard pages < Self.maxDetailPages, let next = connection["pageInfo"]["endCursor"].string,
                        seen.insert(next).inserted
                    else {
                        complete = false
                        connectionComplete = false
                        break
                    }
                    cursor = next
                } while true
            } catch is CancellationError { throw CancellationError() } catch GitHubError.unavailable {
                throw GitHubError.unavailable
            } catch GitHubError.accountMismatch(let actual) {
                throw GitHubError.accountMismatch(actualLogin: actual)
            } catch {
                complete = false
                connectionComplete = false
                firstFailure = firstFailure ?? error
            }
            if name == "reviewThreads" && !connectionComplete { threadsKnown = false }
        }
        if successfulPages == 0, let firstFailure { throw firstFailure }
        // Cached details are saved with every index write, so keep them bounded.
        if checks.count > Self.maxDetailItems {
            // Keep checks that may need attention when the list must be cut.
            checks = Array(
                (checks.filter { $0.outcome.mayNeedAttention } + checks.filter { !$0.outcome.mayNeedAttention })
                    .prefix(Self.maxDetailItems))
            complete = false
        }
        if reviews.count > Self.maxDetailItems {
            reviews = Array(reviews.prefix(Self.maxDetailItems))
            complete = false
        }
        return .init(
            checks: checks, reviews: reviews, unresolvedThreadCount: threadsKnown ? unresolved : nil,
            latestComment: newestComment?.body, latestCommentAuthor: newestComment?.author,
            latestCommentAt: newestComment?.date, commits: commits, fetchedAt: .now, isComplete: complete)
    }
    static let maxDetailPages = 3
    static let maxDetailItems = 100
    private static func displayName(_ name: String) -> String { String(name.prefix(200)) }
    private static func safeURL(_ string: String?) -> URL? {
        guard let string, string.utf8.count <= 2_048, let url = URL(string: string),
            url.isWebLink
        else {
            return nil
        }
        return url
    }
}

public struct GitHubRefreshResult: Sendable {
    public var viewerLogin: String
    public var snapshots: [PullRequestSnapshot]
    public var isComplete: Bool
    public var warning: String?
    public var fetchedAt: Date
    /// Known cards GitHub says don't exist, which leave the board.
    public var goneIDs: Set<String>
    /// Where GitHub now keeps the pull requests of renamed or moved repositories, by their old ID.
    public var moved: [String: PullRequestReference]
    public init(
        viewerLogin: String, snapshots: [PullRequestSnapshot], isComplete: Bool = true,
        warning: String? = nil, fetchedAt: Date = .now, goneIDs: Set<String> = [],
        moved: [String: PullRequestReference] = [:]
    ) {
        self.viewerLogin = viewerLogin
        self.snapshots = snapshots
        self.isComplete = isComplete
        self.warning = warning
        self.fetchedAt = fetchedAt
        self.goneIDs = goneIDs
        self.moved = moved
    }
}

public actor GHClient: GitHubClient {
    private let transport: (any GraphQLTransport)?
    private var retryAt: Date?
    private let maxPages = 200
    /// Without a usable `gh` outside `folder`, every request fails with `executableNotFound`.
    public init(executableURL: URL? = nil, excluding folder: URL? = nil) {
        transport = (executableURL ?? Self.discoverExecutable(excluding: folder)).map {
            GHProcessTransport(executableURL: $0, excluding: folder)
        }
    }
    public init(transport: any GraphQLTransport) { self.transport = transport }

    public nonisolated static func discoverExecutable(preferredPath: String? = nil, excluding folder: URL? = nil)
        -> URL?
    {
        let explicit = preferredPath.map { [$0] } ?? []
        let paths =
            explicit + ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/gh" }
        return paths.first { isUsableExecutable(atPath: $0, excluding: folder) }.map { URL(fileURLWithPath: $0) }
    }

    /// Stow launches only an absolute path named `gh` that resolves to a regular executable file whose permission
    /// bits allow no writes by its group or other users and no setuid or setgid, outside `folder` both where it is
    /// and where it leads. Anything else is ignored, whatever saved state or a restore says.
    public nonisolated static func isUsableExecutable(atPath path: String, excluding folder: URL? = nil) -> Bool {
        checkedExecutable(atPath: path, excluding: folder) != nil
    }

    /// The file `path` resolves to, when `isUsableExecutable` accepts it.
    nonisolated static func checkedExecutable(atPath path: String, excluding folder: URL?) -> URL? {
        guard path.hasPrefix("/"), (path as NSString).lastPathComponent == "gh" else { return nil }
        // A link named gh must also lead to a program named gh, as Homebrew and installer links do.
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        var info = stat()
        guard (resolved as NSString).lastPathComponent == "gh",
            resolved.withCString({ Darwin.lstat($0, &info) }) == 0,
            (info.st_mode & S_IFMT) == S_IFREG,
            info.st_mode & (S_IWGRP | S_IWOTH | S_ISUID | S_ISGID) == 0
        else { return nil }
        if let folder, [path, resolved].contains(where: { URL(fileURLWithPath: $0).isInside(folder) }) {
            return nil
        }
        return FileManager.default.isExecutableFile(atPath: resolved) ? URL(fileURLWithPath: resolved) : nil
    }

    private struct Envelope {
        var data: GraphQLValue
        /// Where each error happened. An empty path is about the whole answer.
        var errorPaths: [[GraphQLValue]]
        /// The top-level fields GitHub found nothing for.
        var notFound: Set<String>

        var hasErrors: Bool { !errorPaths.isEmpty }

        /// True when no error is about what's at `path`, something inside it, or something around it.
        func isClean(at path: [GraphQLValue]) -> Bool {
            !errorPaths.contains { zip($0, path).allSatisfy { $0 == $1 } }
        }

        /// The list at `path`, each node with whether it came without errors.
        func nodes(at path: [String]) -> [(node: GraphQLValue, isClean: Bool)] {
            let keys = path.map(GraphQLValue.string)
            return path.reduce(data) { $0[$1] }.array.enumerated()
                .map { ($0.element, isClean(at: keys + [.integer($0.offset)])) }
        }
    }

    /// With a `login`, throws `accountMismatch` when GitHub answers as another one.
    private func request(
        _ query: String, _ variables: [String: GraphQLValue] = [:], as login: String? = nil
    ) async throws -> Envelope {
        try Task.checkCancellation()
        if let retryAt, retryAt > .now { throw GitHubError.rateLimited(until: retryAt) }
        guard let transport else { throw GitHubError.executableNotFound }
        let response = try await transport.execute(query: query, variables: variables)
        try Task.checkCancellation()
        let headers = Dictionary(
            response.headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { _, last in last })
        let root = try? JSONDecoder().decode(GraphQLValue.self, from: response.body)
        let errors = root?["errors"].array ?? []
        let rateError =
            errors.contains { e in
                let type = e["type"].string ?? e["extensions"]["type"].string ?? e["extensions"]["code"].string ?? ""
                let message = e["message"].string?.lowercased() ?? ""
                return type.uppercased().contains("RATE") || message.contains("rate limit")
                    || message.contains("secondary rate")
            } || root?["message"].string?.lowercased().contains("rate limit") == true
        // Only a refusal backs off, never a rate-limit header alone.
        let limited =
            response.statusCode == 429 || rateError || (response.statusCode == 403 && headers["retry-after"] != nil)
        if limited {
            let after =
                headers["retry-after"].flatMap(Double.init).map { Date.now.addingTimeInterval($0) }
                ?? headers["retry-after"].flatMap(Self.httpDate)
            // The hourly reset applies only when no requests remain.
            let exhausted =
                headers["x-ratelimit-remaining"] == "0" || root?["data"]["rateLimit"]["remaining"].int == 0
            let reset =
                headers["x-ratelimit-reset"].flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
                ?? root?["data"]["rateLimit"]["resetAt"].string.flatMap(Self.date)
            let minimum = Date.now.addingTimeInterval(60)
            retryAt = max(after ?? (exhausted ? reset : nil) ?? minimum, minimum)
        }
        if response.statusCode == 401 { throw GitHubError.authenticationRequired }
        guard let root else {
            if limited, let retryAt { throw GitHubError.rateLimited(until: retryAt) }
            throw GitHubError.invalidResponse
        }
        let data = root["data"]
        if data.isNull {
            if limited, let retryAt { throw GitHubError.rateLimited(until: retryAt) }
            if response.statusCode == 401 || errors.contains(where: { $0["type"].string == "UNAUTHORIZED" }) {
                throw GitHubError.authenticationRequired
            }
            throw GitHubError.requestFailed
        }
        if let login, let actual = data["viewer"]["login"].string,
            login.caseInsensitiveCompare(actual) != .orderedSame
        {
            throw GitHubError.accountMismatch(actualLogin: actual)
        }
        // gh exits nonzero for GraphQL errors even when useful partial data is present.
        var errorPaths = errors.map { $0["path"].array }
        if response.statusCode >= 400 || (errors.isEmpty && response.exitCode != 0) { errorPaths.append([]) }
        let notFound = errors.filter { $0["type"].string == "NOT_FOUND" }.compactMap { $0["path"].array.first?.string }
        return Envelope(data: data, errorPaths: errorPaths, notFound: Set(notFound))
    }

    private static let pageInfo = "pageInfo { hasNextPage endCursor }"
    /// Asked with every query, to tell when the login changed.
    private static let viewerLogin = "viewer { login }"
    private static let recentCommits = "commits(last:3) { nodes { commit { messageHeadline committedDate } } }"
    /// Pull requests per page of the authored list and the review-request search.
    private static let listPageSize = 25
    /// GitHub search returns at most this many results.
    private static let searchResultLimit = 1000
    /// Review requests per pull request in a list; `StowReviewerPage` fetches the rest.
    private static let reviewRequests =
        "reviewRequests(first:10) { nodes { requestedReviewer { __typename ... on User { id login } ... on Team { id name } } } \(pageInfo) }"
    /// The last review threads, with no comment text.
    private static let reviewThreads =
        "reviewThreads(last:\(ReviewActivity.threadLimit)) { totalCount nodes { isResolved comments(last:1) { nodes { author { login } createdAt } } } }"
    /// The latest approving or rejecting review of each reviewer with write access and the commit it reviewed, with
    /// no text.
    private static let latestReviews =
        "latestOpinionatedReviews(first:\(latestReviewLimit), writersOnly:true) { totalCount nodes { state commit { oid } } }"
    private static let latestReviewLimit = 10
    private static let fields = """
        id number title url state isDraft mergeable mergeStateStatus reviewDecision createdAt updatedAt headRefOid
        author { login } repository { name owner { login } }
        statusCheckRollup { state }
        \(reviewRequests)
        \(reviewThreads)
        \(latestReviews)
        """
    /// Your latest review and the newest commit, asked only of the reviewed search.
    private static let reviewedFields =
        "viewerLatestReview { submittedAt } commits(last:1) { nodes { commit { committedDate } } }"

    public func refresh(
        pins: [PullRequestReference], previous: [PullRequestSnapshot], expectedViewerLogin: String? = nil
    ) async throws -> GitHubRefreshResult {
        try await refresh(
            pins: pins, previous: previous, expectedViewerLogin: expectedViewerLogin, includeReviewed: false)
    }

    public func refresh(
        pins: [PullRequestReference], previous: [PullRequestSnapshot], expectedViewerLogin: String?,
        includeReviewed: Bool
    ) async throws -> GitHubRefreshResult {
        let now = Date.now
        let first = try await request(
            """
            query StowViewer { viewer { id login pullRequests(first:\(Self.listPageSize), states:OPEN, orderBy:{field:UPDATED_AT,direction:DESC}) { nodes { \(Self.fields) } \(Self.pageInfo) } } }
            """)
        guard let login = first.data["viewer"]["login"].string, let viewerID = first.data["viewer"]["id"].string else {
            throw GitHubError.invalidResponse
        }
        // Another account's answer is never used: stop before resolving old refs or fetching more.
        if let expectedViewerLogin, expectedViewerLogin.caseInsensitiveCompare(login) != .orderedSame {
            throw GitHubError.accountMismatch(actualLogin: login)
        }
        var complete = !first.hasErrors
        var nodes: [String: (GraphQLValue, Bool)] = [:]
        func collect(_ values: [(node: GraphQLValue, isClean: Bool)], authored: Bool = false) {
            for (node, isClean) in values {
                if authored && node["author"]["login"].string?.caseInsensitiveCompare(login) != .orderedSame {
                    continue
                }
                if let ref = Self.reference(node) { nodes[ref.id] = (node, isClean) }
            }
        }
        let authoredPath = ["viewer", "pullRequests", "nodes"]
        collect(first.nodes(at: authoredPath), authored: true)
        var oldByID = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let pinnedIDs = Set(pins.map(\.id))
        var notFound: [PullRequestReference] = []
        var goneIDs = Set<String>()
        var moved: [String: PullRequestReference] = [:]
        var reviewedNodes: [String: GraphQLValue] = [:]
        var reviewedComplete = false
        do {
            var connection = first.data["viewer"]["pullRequests"]
            var pages = 1
            var seen = Set<String>()
            while connection["pageInfo"]["hasNextPage"].bool == true {
                guard pages < maxPages, let cursor = connection["pageInfo"]["endCursor"].string,
                    seen.insert(cursor).inserted
                else {
                    complete = false
                    break
                }
                let page = try await request(
                    """
                    query StowAuthored($cursor:String!) { viewer { login pullRequests(first:\(Self.listPageSize), after:$cursor, states:OPEN, orderBy:{field:UPDATED_AT,direction:DESC}) { nodes { \(Self.fields) } \(Self.pageInfo) } } }
                    """, ["cursor": .string(cursor)], as: login)
                connection = page.data["viewer"]["pullRequests"]
                complete = complete && !page.hasErrors && Self.validConnection(connection)
                collect(page.nodes(at: authoredPath), authored: true)
                pages += 1
            }
            complete = complete && Self.validConnection(connection)
            let requestsComplete = try await search(
                "StowReviewRequests", "is:pr is:open user-review-requested:@me", selection: Self.fields, as: login
            ) { collect($0) }
            complete = complete && requestsComplete
            if includeReviewed {
                reviewedComplete = try await search(
                    "StowReviewed", "is:pr is:open reviewed-by:@me -author:@me",
                    selection: "\(Self.fields) \(Self.reviewedFields)", as: login
                ) { values in
                    for (node, isClean) in values {
                        guard let ref = Self.reference(node) else { continue }
                        reviewedNodes[ref.id] = node
                        // Another list's good copy stays.
                        if nodes[ref.id]?.1 != true { nodes[ref.id] = (node, isClean) }
                    }
                }
                complete = complete && reviewedComplete
            }

            // Pins and known cards the lists returned without errors need no request of their own.
            let listed = Set(nodes.filter { $0.value.1 }.keys)
            let references = Dictionary(
                (pins + previous.map(\.reference)).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }
            ).values.filter { !listed.contains($0.id) }.sorted { $0.id < $1.id }
            for start in stride(from: 0, to: references.count, by: 25) {
                let batch = Array(references[start..<min(start + 25, references.count)])
                var aliases: [String: PullRequestReference] = [:]
                var selections: [String] = []
                for (index, ref) in batch.enumerated() {
                    guard ref.host.lowercased() == "github.com" else {
                        complete = false
                        continue
                    }
                    let alias = "pr\(index)"
                    aliases[alias] = ref
                    selections.append(
                        "\(alias): repository(owner:\(Self.literal(ref.owner)),name:\(Self.literal(ref.repository))) { pullRequest(number:\(ref.number)) { \(Self.fields) } }"
                    )
                }
                if selections.isEmpty { continue }
                let page = try await request(
                    "query StowPinned { \(Self.viewerLogin) \(selections.joined(separator: " ")) }", as: login)
                if !page.isClean(at: [.string("viewer")]) { complete = false }
                for (alias, ref) in aliases {
                    let node = page.data[alias]["pullRequest"]
                    let isClean = page.isClean(at: [.string(alias)])
                    if node.isNull {
                        if page.notFound.contains(alias) {
                            // An unpinned card goes once it was never read, or wasn't found twice in a row.
                            let old = oldByID[ref.id]
                            if !pinnedIDs.contains(ref.id), old?.nodeID == nil || old?.isUnavailable == true {
                                goneIDs.insert(ref.id)
                                continue
                            }
                            notFound.append(ref)
                        } else {
                            complete = false
                        }
                        // Explicit resolution failure retains the old card and never fabricates a terminal state.
                        nodes[ref.id] = (.object(["_unavailable": .bool(true)]), false)
                        continue
                    }
                    complete = complete && isClean
                    let current = Self.reference(node) ?? ref
                    if current.id != ref.id { moved[ref.id] = current }
                    if nodes[current.id]?.1 != true { nodes[current.id] = (node, isClean) }
                }
            }
        } catch is CancellationError { throw CancellationError() } catch GitHubError.accountMismatch(let actual) {
            throw GitHubError.accountMismatch(actualLogin: actual)
        } catch { complete = false }

        var snapshots: [PullRequestSnapshot] = []
        for (oldID, reference) in moved where oldByID[reference.id] == nil {
            oldByID[reference.id] = oldByID[oldID]
        }
        let refsByID = Dictionary(
            (pins + previous.map(\.reference)).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in nodes.keys.sorted() {
            guard let (node, valid) = nodes[id] else { continue }
            if node["_unavailable"].bool == true {
                guard let ref = refsByID[id] else { continue }
                var snapshot = oldByID[id] ?? PullRequestSnapshot(reference: ref, title: ref.displayName)
                snapshot.isUnavailable = true
                snapshot.markStale()
                snapshot.readinessIsComplete = false
                snapshot.fetchedAt = now
                snapshots.append(snapshot)
                continue
            }
            var requestNodes = node["reviewRequests"]["nodes"].array
            var requestComplete = valid && Self.validConnection(node["reviewRequests"])
            do {
                var connection = node["reviewRequests"]
                var pages = 1
                var seen = Set<String>()
                while connection["pageInfo"]["hasNextPage"].bool == true {
                    guard pages < maxPages, let cursor = connection["pageInfo"]["endCursor"].string,
                        let nodeID = node["id"].string, seen.insert(cursor).inserted
                    else {
                        requestComplete = false
                        break
                    }
                    let page = try await request(
                        """
                        query StowReviewerPage($id:ID!,$cursor:String!) { \(Self.viewerLogin) node(id:$id) { ... on PullRequest { reviewRequests(first:100,after:$cursor) { nodes { requestedReviewer { __typename ... on User { id login } ... on Team { id name } } } \(Self.pageInfo) } } } }
                        """, ["id": .string(nodeID), "cursor": .string(cursor)], as: login)
                    connection = page.data["node"]["reviewRequests"]
                    requestNodes += connection["nodes"].array
                    requestComplete = requestComplete && !page.hasErrors && Self.validConnection(connection)
                    pages += 1
                }
            } catch is CancellationError { throw CancellationError() } catch GitHubError.accountMismatch(let actual) {
                throw GitHubError.accountMismatch(actualLogin: actual)
            } catch { requestComplete = false }
            complete = complete && requestComplete
            guard
                var snapshot = Self.snapshot(
                    node, viewerLogin: login, viewerID: viewerID,
                    requests: requestNodes, isClean: valid, complete: requestComplete, now: now)
            else {
                complete = false
                continue
            }
            if let old = oldByID[id] {
                snapshot.observedStateSince = Self.sameObservedState(old, snapshot) ? old.observedStateSince : now
                snapshot.terminalObservedAt = snapshot.state == "OPEN" ? nil : (old.terminalObservedAt ?? now)
                snapshot.details = old.details
            }
            if let reviewed = reviewedNodes[id] {
                snapshot.isReviewedByViewer = true
                snapshot.viewerLatestReviewAt = reviewed["viewerLatestReview"]["submittedAt"].string.flatMap(Self.date)
                snapshot.newestCommitAt =
                    reviewed["commits"]["nodes"].array.last?["commit"]["committedDate"].string.flatMap(Self.date)
            } else if includeReviewed, !reviewedComplete, oldByID[id]?.isReviewedByViewer == true {
                // A search that couldn't finish keeps the mark, without its dates.
                snapshot.isReviewedByViewer = true
            }
            snapshots.append(snapshot)
        }
        // On an incomplete fetch, absence conveys nothing. Retain previous data, marked stale.
        if !complete {
            let present = Set(snapshots.map(\.id))
            for var old in previous
            where !present.contains(old.id) && !goneIDs.contains(old.id) && moved[old.id] == nil {
                old.markStale()
                old.readinessIsComplete = false
                snapshots.append(old)
            }
        }
        let warning: String?
        if complete {
            warning = notFound.isEmpty ? nil : Self.notFoundWarning(notFound)
        } else if let retryAt, retryAt > .now {
            warning = GitHubError.rateLimited(until: retryAt).localizedDescription + " Partial results are retained."
        } else {
            warning =
                "Some GitHub data could not be refreshed. Existing cards are retained; incomplete cards cannot be ready."
        }
        return .init(
            viewerLogin: login, snapshots: snapshots, isComplete: complete && notFound.isEmpty, warning: warning,
            fetchedAt: now, goneIDs: goneIDs, moved: moved)
    }

    private static func notFoundWarning(_ references: [PullRequestReference]) -> String {
        let names = references.map(\.displayName).sorted()
        let others = names.count > 1 ? " and \(names.count - 1) more" : ""
        return "GitHub can’t find \(names[0])\(others). Check the link and your access, or unpin it."
    }

    /// Follows every page of a search, the same way for each list; false when it couldn't read them all.
    private func search(
        _ operation: String, _ query: String, selection: String, as login: String,
        collecting: ([(node: GraphQLValue, isClean: Bool)]) -> Void
    ) async throws -> Bool {
        var complete = true
        var cursor: String?
        var seen = Set<String>()
        var pages = 0
        repeat {
            let page = try await request(
                """
                query \(operation)($cursor:String) { \(Self.viewerLogin) search(query:"\(query)", type:ISSUE, first:\(Self.listPageSize), after:$cursor) { issueCount nodes { ... on PullRequest { \(selection) } } \(Self.pageInfo) } }
                """, ["cursor": cursor.map(GraphQLValue.string) ?? .null], as: login)
            let search = page.data["search"]
            complete = complete && !page.hasErrors && Self.validConnection(search)
            if (search["issueCount"].int ?? 0) > Self.searchResultLimit { complete = false }
            collecting(page.nodes(at: ["search", "nodes"]))
            pages += 1
            if search["pageInfo"]["hasNextPage"].bool != true { break }
            guard pages < maxPages, let next = search["pageInfo"]["endCursor"].string, seen.insert(next).inserted
            else { return false }
            cursor = next
        } while true
        return complete
    }

    private static func snapshot(
        _ node: GraphQLValue, viewerLogin: String, viewerID: String,
        requests: [GraphQLValue], isClean: Bool, complete: Bool, now: Date
    ) -> PullRequestSnapshot? {
        guard let ref = reference(node), let title = node["title"].string else { return nil }
        let author = node["author"]["login"].string
        // No checks are known only from an answer without errors.
        let checksKnown =
            node["statusCheckRollup"]["state"].string != nil
            || (isClean && node.object.keys.contains("statusCheckRollup") && node["statusCheckRollup"].isNull)
        let direct = requests.contains {
            $0["requestedReviewer"]["__typename"].string == "User" && $0["requestedReviewer"]["id"].string == viewerID
        }
        let requestTypesKnown = requests.allSatisfy {
            let reviewer = $0["requestedReviewer"]
            return switch reviewer["__typename"].string {
            case "Team", "Bot", "Mannequin", "EnterpriseTeam": true
            case "User": reviewer["id"].string != nil
            default: false
            }
        }
        let state = node["state"].string ?? "UNKNOWN"
        let mergeable = node["mergeable"].string
        let mergeState = node["mergeStateStatus"].string
        let review = node["reviewDecision"].string
        let checks = node["statusCheckRollup"]["state"].string
        let fieldsKnown =
            node["id"].string != nil && author != nil && node["isDraft"].bool != nil
            && ["OPEN", "CLOSED", "MERGED"].contains(state)
            && ["MERGEABLE", "CONFLICTING"].contains(mergeable ?? "")
            && ["BEHIND", "BLOCKED", "CLEAN", "DIRTY", "DRAFT", "HAS_HOOKS", "UNSTABLE"].contains(mergeState ?? "")
            && node.object.keys.contains("reviewDecision")
            && (node["reviewDecision"].isNull
                || review.flatMap(ReviewDecision.init(githubValue:)) != nil)
            && checksKnown
            && (checks == nil || ["SUCCESS", "FAILURE", "ERROR", "PENDING", "EXPECTED"].contains(checks!))
        let readyComplete = complete && fieldsKnown && requestTypesKnown
        var snapshot = PullRequestSnapshot(
            reference: ref, title: title, nodeID: node["id"].string, authorLogin: author,
            isViewerAuthor: author.map { $0.caseInsensitiveCompare(viewerLogin) == .orderedSame }, state: state,
            isDraft: node["isDraft"].bool, mergeable: mergeable, mergeStateStatus: mergeState, reviewDecision: review,
            checksState: checks, checksKnown: checksKnown,
            hasDirectReviewRequest: direct ? true : (complete && requestTypesKnown ? false : nil),
            readinessIsComplete: readyComplete, createdAt: node["createdAt"].string.flatMap(date),
            updatedAt: node["updatedAt"].string.flatMap(date),
            fetchedAt: now, observedStateSince: now,
            terminalObservedAt: state == "CLOSED" || state == "MERGED" ? now : nil,
            isStale: !complete)
        snapshot.reviewActivity = reviewActivity(node["reviewThreads"])
        snapshot.latestReviewStates = latestReviewStates(
            node["latestOpinionatedReviews"], head: node["headRefOid"].string)
        return snapshot
    }

    /// Every review thread, or nil when the pull request has more than a refresh reads or one can't be read.
    private static func reviewActivity(_ connection: GraphQLValue) -> ReviewActivity? {
        guard let total = connection["totalCount"].int, total <= ReviewActivity.threadLimit,
            case .array(let nodes) = connection["nodes"], nodes.count == total
        else { return nil }
        var threads: [ReviewThreadSummary] = []
        for node in nodes {
            guard let resolved = node["isResolved"].bool, case .array(let comments) = node["comments"]["nodes"] else {
                return nil
            }
            threads.append(
                .init(
                    isResolved: resolved, lastCommentAuthor: comments.last?["author"]["login"].string,
                    lastCommentAt: comments.last?["createdAt"].string.flatMap(date)))
        }
        return ReviewActivity(threads: threads)
    }

    /// The states of every latest review, leaving out approvals of an earlier commit than `head`. Nil when there
    /// are more than a refresh reads, or a state, a reviewed commit, or the head can't be read.
    private static func latestReviewStates(_ connection: GraphQLValue, head: String?) -> [String]? {
        guard let head, let total = connection["totalCount"].int, total <= latestReviewLimit,
            case .array(let nodes) = connection["nodes"], nodes.count == total
        else { return nil }
        var states: [String] = []
        for node in nodes {
            guard let state = node["state"].string, let commit = node["commit"]["oid"].string else { return nil }
            if state != "APPROVED" || commit == head { states.append(state) }
        }
        return states
    }

    private static func reference(_ node: GraphQLValue) -> PullRequestReference? {
        guard let owner = node["repository"]["owner"]["login"].string, let repo = node["repository"]["name"].string,
            let number = node["number"].int, number > 0
        else { return nil }
        return .init(owner: owner, repository: repo, number: number)
    }
    private static func validConnection(_ connection: GraphQLValue) -> Bool {
        guard case .array = connection["nodes"] else { return false }
        return connection["pageInfo"]["hasNextPage"].bool != nil
    }
    private static func sameObservedState(_ a: PullRequestSnapshot, _ b: PullRequestSnapshot) -> Bool {
        a.state == b.state && a.isDraft == b.isDraft && a.mergeable == b.mergeable
            && a.mergeStateStatus == b.mergeStateStatus
            && a.reviewDecision == b.reviewDecision && a.checksState == b.checksState && a.checksKnown == b.checksKnown
            && a.hasDirectReviewRequest == b.hasDirectReviewRequest && a.readinessIsComplete == b.readinessIsComplete
    }
    private static func literal(_ string: String) -> String {
        // JSON string literals are also safe GraphQL string literals; never interpolate unescaped names.
        String(data: try! JSONEncoder().encode(string), encoding: .utf8)!
    }
    private static func date(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: string)
            ?? {
                formatter.formatOptions.insert(.withFractionalSeconds)
                return formatter.date(from: string)
            }()
    }
    private static func httpDate(_ string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: string)
    }
}
