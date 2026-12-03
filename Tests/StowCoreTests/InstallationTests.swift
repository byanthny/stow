import Foundation
import XCTest

@testable import StowCore

final class InstallationTests: XCTestCase {
    private let applications = [
        URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/Users/example/Applications"),
    ]
    private let download = DiskImage(
        image: URL(fileURLWithPath: "/Users/example/Downloads/Stow-0.5.0.dmg"),
        mountPoints: ["/Volumes/Stow 0.5.0"])

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "StowInstallationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func makeApp(at url: URL, marker: String) throws {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try Data(marker.utf8).write(to: contents.appendingPathComponent("marker"))
    }

    private func marker(_ app: URL) throws -> String {
        try String(decoding: Data(contentsOf: app.appendingPathComponent("Contents/marker")), as: UTF8.self)
    }

    func testLocationIsApplicationsForEveryApplicationsFolderAndItsSubfolders() {
        for path in ["/Applications/Stow.app", "/Applications/Tools/Stow.app", "/Users/example/Applications/Stow.app"] {
            let location = AppLocation(bundle: URL(fileURLWithPath: path), applications: applications) {
                XCTFail("Looked for disk images for \(path)")
                return []
            }
            XCTAssertEqual(location, .applications, path)
        }
    }

    func testLocationFindsTheMountedDiskImageAStowRunsFrom() {
        let location = AppLocation(
            bundle: URL(fileURLWithPath: "/Volumes/Stow 0.5.0/Stow.app"), applications: applications
        ) { [download] }
        XCTAssertEqual(location, .diskImage(volume: "/Volumes/Stow 0.5.0", image: download))
    }

    func testLocationIsAFolderOutsideApplicationsAndDiskImages() {
        for path in [
            "/Users/example/Downloads/Stow.app", "/ApplicationsExtra/Stow.app", "/Volumes/Stow 0.5.0X/Stow.app",
            "/Volumes/External/Stow.app",
        ] {
            let location = AppLocation(bundle: URL(fileURLWithPath: path), applications: applications) { [download] }
            XCTAssertEqual(location, .folder, path)
        }
    }

    func testATranslocatedPathThatCouldNotBeResolvedIsUnknown() {
        let path = "/private/var/folders/xy/abc/T/AppTranslocation/0A1B2C3D/d/Stow.app"
        let location = AppLocation(bundle: URL(fileURLWithPath: path), applications: applications) { [download] }
        XCTAssertEqual(location, .unknown)
        XCTAssertFalse(location.offersMove)
    }

    func testOnlyDiskImagesAndFoldersOfferTheMove() {
        XCTAssertFalse(AppLocation.applications.offersMove)
        XCTAssertTrue(AppLocation.folder.offersMove)
        XCTAssertTrue(AppLocation.diskImage(volume: "/Volumes/Stow 0.5.0", image: download).offersMove)
    }

    func testDiskImagesComeFromHdiutilInfoAndUnreadableOutputListsNone() throws {
        let plist: [String: Any] = [
            "framework": "123",
            "images": [
                [
                    "image-path": "/Users/example/Downloads/Stow-0.5.0.dmg",
                    "system-entities": [
                        ["content-hint": "GUID_partition_scheme", "dev-entry": "/dev/disk9"],
                        [
                            "content-hint": "Apple_HFS", "dev-entry": "/dev/disk9s1",
                            "mount-point": "/Volumes/Stow 0.5.0",
                        ],
                    ],
                ],
                ["image-path": "/Users/example/Other.dmg", "system-entities": [["dev-entry": "/dev/disk10"]]],
                ["system-entities": [["mount-point": "/Volumes/NoImage"]]],
            ],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        XCTAssertEqual(
            DiskImage.parse(data),
            [download, DiskImage(image: URL(fileURLWithPath: "/Users/example/Other.dmg"), mountPoints: [])])
        XCTAssertEqual(DiskImage.parse(Data("not a plist".utf8)), [])
    }

    func testOnlyStowDownloadsCountAsStowDiskImages() {
        for name in ["Stow-0.5.0.dmg", "Stow-0.5.0 (1).dmg", "Stow-0.5.0.DMG"] {
            XCTAssertTrue(DiskImage(image: URL(fileURLWithPath: "/tmp/\(name)"), mountPoints: []).isStowDownload, name)
        }
        for name in ["Stow.dmg", "Other-0.5.0.dmg", "Stow-0.5.0.dmg.zip", "stow-0.5.0.iso"] {
            XCTAssertFalse(DiskImage(image: URL(fileURLWithPath: "/tmp/\(name)"), mountPoints: []).isStowDownload, name)
        }
    }

    func testInstallingFromADiskImageCopiesAndTrashesTheOlderCopy() throws {
        let root = try directory()
        let source = root.appendingPathComponent("Volume/Stow.app")
        let destination = root.appendingPathComponent("Applications/Stow.app")
        try makeApp(at: source, marker: "new")
        try makeApp(at: destination, marker: "old")
        var trashed: [URL] = []
        try Installer.install(source, at: destination, copying: true) { url in
            trashed.append(url)
            try FileManager.default.removeItem(at: url)
        }
        XCTAssertEqual(try marker(destination), "new")
        XCTAssertEqual(try marker(source), "new", "A disk image keeps its copy")
        XCTAssertEqual(trashed, [destination])
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path),
            ["Stow.app"])
    }

    func testInstallingFromAFolderMovesTheApp() throws {
        let root = try directory()
        let source = root.appendingPathComponent("Downloads/Stow.app")
        let destination = root.appendingPathComponent("Applications/Stow.app")
        try makeApp(at: source, marker: "new")
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Installer.install(source, at: destination, copying: false) { _ in XCTFail("Nothing to trash") }
        XCTAssertEqual(try marker(destination), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testAFailedInstallPutsTheAppBackAndKeepsTheOlderCopy() throws {
        let root = try directory()
        let source = root.appendingPathComponent("Downloads/Stow.app")
        let destination = root.appendingPathComponent("Applications/Stow.app")
        try makeApp(at: source, marker: "new")
        try makeApp(at: destination, marker: "old")
        struct TrashFailed: Error {}
        XCTAssertThrowsError(
            try Installer.install(source, at: destination, copying: false) { _ in throw TrashFailed() })
        XCTAssertEqual(try marker(source), "new")
        XCTAssertEqual(try marker(destination), "old")
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path),
            ["Stow.app"])
    }

    func testCleanupEjectsThenTrashesOnlyAStowDownloadForThatVolume() {
        let volume = "/Volumes/Stow 0.5.0"
        var calls: [String] = []
        let result = Installer.cleanUp(
            volume: volume, images: [download], eject: { calls.append("eject \($0)") },
            trash: { calls.append("trash \($0.path)") })
        XCTAssertEqual(result, .trashed)
        XCTAssertEqual(calls, ["eject /Volumes/Stow 0.5.0", "trash /Users/example/Downloads/Stow-0.5.0.dmg"])
    }

    func testCleanupKeepsTheImageWhenEjectingFailsOrItIsNotAStowDownload() {
        let volume = "/Volumes/Stow 0.5.0"
        struct Busy: Error {}
        var trashed = false
        XCTAssertEqual(
            Installer.cleanUp(
                volume: volume, images: [download], eject: { _ in throw Busy() }, trash: { _ in trashed = true }),
            .ejectFailed)
        let other = DiskImage(image: URL(fileURLWithPath: "/Users/example/Downloads/Other.dmg"), mountPoints: [volume])
        var ejected = false
        XCTAssertEqual(
            Installer.cleanUp(
                volume: volume, images: [other], eject: { _ in ejected = true }, trash: { _ in trashed = true }),
            .notAStowDiskImage)
        XCTAssertEqual(
            Installer.cleanUp(
                volume: volume, images: [], eject: { _ in ejected = true }, trash: { _ in trashed = true }),
            .notAStowDiskImage)
        XCTAssertFalse(trashed)
        XCTAssertFalse(ejected)
    }

    func testMoveArgumentsRoundTripAndIgnoreMalformedValues() {
        let move = MoveArguments(movedFrom: 4242, ejectVolume: "/Volumes/Stow 0.5.0")
        XCTAssertEqual(MoveArguments(["/Applications/Stow.app/Contents/MacOS/Stow"] + move.arguments), move)
        XCTAssertEqual(MoveArguments(["Stow"]), MoveArguments())
        XCTAssertEqual(MoveArguments(["Stow", "--stow-moved-from", "nope"]), MoveArguments())
        XCTAssertEqual(MoveArguments(["Stow", "--stow-moved-from", "0"]), MoveArguments())
        XCTAssertEqual(
            MoveArguments(["Stow", "--stow-moved-from", "12", "--stow-eject", "relative/path"]),
            MoveArguments(movedFrom: 12))
        XCTAssertEqual(
            MoveArguments(["Stow", "--stow-eject", "/Volumes/Stow 0.5.0"]), MoveArguments(),
            "Ejecting needs the process that moved")
        XCTAssertEqual(
            MoveArguments(["Stow", "--stow-moved-from", "12", "--stow-eject", "/Users/example"]),
            MoveArguments(movedFrom: 12), "Only a volume can be ejected")
        XCTAssertEqual(
            MoveArguments(["Stow", "--stow-moved-from", "12", "--stow-eject", "/Volumes/Stow/../../Users"]),
            MoveArguments(movedFrom: 12))
    }

    func testWaitingForAProcessReturnsOnceItExitsOrAtTheTimeout() async throws {
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["0.3"]
        try sleeper.run()
        let start = ContinuousClock.now
        let exited = await ProcessExit.wait(for: sleeper.processIdentifier, timeout: 5)
        XCTAssertTrue(exited)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(3))

        let lingering = Process()
        lingering.executableURL = URL(fileURLWithPath: "/bin/sleep")
        lingering.arguments = ["30"]
        try lingering.run()
        addTeardownBlock { lingering.terminate() }
        let stillRunning = await ProcessExit.wait(for: lingering.processIdentifier, timeout: 0.2)
        XCTAssertFalse(stillRunning)

        sleeper.waitUntilExit()
        let gone = await ProcessExit.wait(for: sleeper.processIdentifier, timeout: 5)
        XCTAssertTrue(gone, "A process that already exited needs no wait")
    }
}
