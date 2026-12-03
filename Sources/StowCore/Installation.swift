import Foundation

/// Where a running Stow was opened from, which decides whether it offers to move to Applications.
public enum AppLocation: Equatable, Sendable {
    /// In an Applications folder.
    case applications
    /// On a mounted disk image, at the volume's mount point.
    case diskImage(volume: String, image: DiskImage)
    /// Anywhere else, such as Downloads or a volume that isn't a disk image.
    case folder
    /// A translocated copy whose real location couldn't be found.
    case unknown

    /// Where `bundle`, the app's real location, sits. `diskImages` is asked only for a bundle under /Volumes.
    public init(bundle: URL, applications: [URL], diskImages: () -> [DiskImage]) {
        let path = bundle.standardizedFileURL.path
        if applications.contains(where: { path.hasPrefix($0.standardizedFileURL.path + "/") }) {
            self = .applications
        } else if path.contains("/AppTranslocation/") {
            self = .unknown
        } else if path.hasPrefix("/Volumes/") {
            let volume = "/Volumes/" + path.dropFirst("/Volumes/".count).prefix { $0 != "/" }
            if let image = diskImages().first(where: { $0.mountPoints.contains(volume) }) {
                self = .diskImage(volume: volume, image: image)
            } else {
                self = .folder
            }
        } else {
            self = .folder
        }
    }

    /// Whether Stow offers to move itself to Applications from here.
    public var offersMove: Bool {
        switch self {
        case .diskImage, .folder: true
        case .applications, .unknown: false
        }
    }
}

/// A mounted disk image, as `hdiutil info -plist` lists it.
public struct DiskImage: Equatable, Sendable {
    public var image: URL
    /// Where its volumes are mounted, such as `/Volumes/Stow 0.5.0`.
    public var mountPoints: [String]

    public init(image: URL, mountPoints: [String]) {
        self.image = image
        self.mountPoints = mountPoints
    }

    /// The images in `hdiutil info -plist` output. Output that can't be read lists none.
    public static func parse(_ data: Data) -> [DiskImage] {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let images = plist["images"] as? [[String: Any]]
        else { return [] }
        return images.compactMap { entry in
            guard let path = entry["image-path"] as? String else { return nil }
            let entities = entry["system-entities"] as? [[String: Any]] ?? []
            let mounts = entities.compactMap { $0["mount-point"] as? String }
            return DiskImage(image: URL(fileURLWithPath: path), mountPoints: mounts)
        }
    }

    /// Whether the image is named like a downloaded Stow release, the only kind Stow moves to the Trash.
    public var isStowDownload: Bool {
        let name = image.lastPathComponent
        return name.hasPrefix("Stow-") && name.lowercased().hasSuffix(".dmg")
    }
}

/// Moving Stow into Applications.
public enum Installer {
    /// What cleaning up after a move from a disk image did.
    public enum Cleanup: Equatable, Sendable {
        case trashed
        case ejectFailed
        case trashFailed
        case notAStowDiskImage
    }

    /// Puts the app at `destination`: a copy when `copying`, else the app itself. An app already there goes to the
    /// Trash. On failure the app and any older copy stay where they were.
    public static func install(
        _ source: URL, at destination: URL, copying: Bool, trash: (URL) throws -> Void
    ) throws {
        let files = FileManager.default
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent)-\(UUID().uuidString)", isDirectory: true)
        do {
            if copying {
                try files.copyItem(at: source, to: staging)
            } else {
                try files.moveItem(at: source, to: staging)
            }
        } catch {
            try? files.removeItem(at: staging)
            throw error
        }
        do {
            if files.fileExists(atPath: destination.path) { try trash(destination) }
            try files.moveItem(at: staging, to: destination)
        } catch {
            if copying { try? files.removeItem(at: staging) } else { try? files.moveItem(at: staging, to: source) }
            throw error
        }
    }

    /// After the old copy quits: ejects `volume`, then moves its image to the Trash, only for a Stow download that
    /// `images` lists for that volume and only once the eject worked.
    public static func cleanUp(
        volume: String, images: [DiskImage], eject: (String) throws -> Void, trash: (URL) throws -> Void
    ) -> Cleanup {
        guard let image = images.first(where: { $0.mountPoints.contains(volume) }),
            image.isStowDownload
        else { return .notAStowDiskImage }
        do { try eject(volume) } catch { return .ejectFailed }
        do { try trash(image.image) } catch { return .trashFailed }
        return .trashed
    }
}

/// What a launch says about a move: the process that moved Stow, and the volume to eject after it quits.
public struct MoveArguments: Equatable, Sendable {
    public var movedFrom: pid_t?
    public var ejectVolume: String?

    public init(movedFrom: pid_t? = nil, ejectVolume: String? = nil) {
        self.movedFrom = movedFrom
        self.ejectVolume = ejectVolume
    }

    /// Reads process arguments. A volume to eject counts only with the process that moved, and only under /Volumes.
    public init(_ arguments: [String]) {
        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            return arguments[index + 1]
        }
        self.init()
        guard let pid = value(after: "--stow-moved-from").flatMap({ pid_t($0) }), pid > 0 else { return }
        movedFrom = pid
        // Only a mount point directly under /Volumes.
        if let path = value(after: "--stow-eject"), path.hasPrefix("/Volumes/"),
            !path.dropFirst("/Volumes/".count).contains("/"), path != "/Volumes/..", path != "/Volumes/."
        {
            ejectVolume = path
        }
    }

    /// The arguments to launch the moved copy with.
    public var arguments: [String] {
        var arguments: [String] = []
        if let movedFrom { arguments += ["--stow-moved-from", String(movedFrom)] }
        if let ejectVolume { arguments += ["--stow-eject", ejectVolume] }
        return arguments
    }
}
