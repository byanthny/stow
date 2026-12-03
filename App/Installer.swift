import AppKit
import StowCore

/// Offers to move Stow into Applications, and finishes a move once the moved copy runs.
@MainActor
enum MoveToApplications {
    /// Set on this Mac when someone asks not to be offered the move again.
    static let declinedKey = "StowDeclinedMoveToApplications"
    static let destination = URL(fileURLWithPath: "/Applications/Stow.app")

    /// Offers the move when Stow runs outside Applications. Returns true once the moved copy is starting, when this
    /// process should quit.
    static func offerIfNeeded() async -> Bool {
        guard !UserDefaults.standard.bool(forKey: declinedKey) else { return false }
        let bundle = originalBundleURL()
        let applications = FileManager.default.urls(for: .applicationDirectory, in: .allDomainsMask)
        let location = AppLocation(bundle: bundle, applications: applications, diskImages: mountedDiskImages)
        guard location.offersMove else { return false }

        let dontAsk = NSButton(checkboxWithTitle: "Don't ask again", target: nil, action: nil)
        guard FileManager.default.isWritableFile(atPath: destination.deletingLastPathComponent().path) else {
            StowAlert.run(
                "Move Stow to Applications",
                "This account can't add apps to Applications. To keep Stow, drag it into Applications in Finder, or ask an administrator to.",
                buttons: ["OK"], accessory: dontAsk)
            if dontAsk.state == .on { UserDefaults.standard.set(true, forKey: declinedKey) }
            return false
        }

        var diskImage: (volume: String, image: DiskImage)?
        if case .diskImage(let volume, let image) = location { diskImage = (volume, image) }
        let eject = NSButton(
            checkboxWithTitle: "Eject the disk image and move it to the Trash", target: nil, action: nil)
        let options = NSStackView(views: diskImage?.image.isStowDownload == true ? [eject, dontAsk] : [dontAsk])
        options.orientation = .vertical
        options.alignment = .leading
        options.setFrameSize(options.fittingSize)
        var detail =
            diskImage == nil
            ? "Stow is running from \(FileManager.default.displayName(atPath: bundle.deletingLastPathComponent().path)). Move it to Applications to keep it with your other apps."
            : "Stow is running from its disk image. Move it to Applications to keep it after you eject the disk image."
        if FileManager.default.fileExists(atPath: destination.path) {
            detail += " The copy of Stow already in Applications goes to the Trash."
        }
        let choice = StowAlert.run(
            "Move Stow to Applications?", detail, buttons: ["Move to Applications", "Not Now"], accessory: options)
        guard choice == 0 else {
            if dontAsk.state == .on { UserDefaults.standard.set(true, forKey: declinedKey) }
            return false
        }

        do {
            try Installer.install(bundle, at: destination, copying: diskImage != nil) {
                try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
            }
        } catch {
            StowAlert.run(
                "Stow couldn't move to Applications",
                "\(error.localizedDescription) To keep Stow, drag it into Applications in Finder.", buttons: ["OK"])
            return false
        }
        let move = MoveArguments(
            movedFrom: ProcessInfo.processInfo.processIdentifier,
            ejectVolume: eject.state == .on ? diskImage?.volume : nil)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = move.arguments
        do {
            _ = try await NSWorkspace.shared.openApplication(at: destination, configuration: configuration)
        } catch {
            StowAlert.run("Stow is in Applications", "Open Stow from Applications to keep using it.", buttons: ["OK"])
        }
        return true
    }

    /// In the moved copy, after the old one quit: ejects the disk image and moves it to the Trash, as asked.
    static func finishMove(_ move: MoveArguments) async {
        guard move.movedFrom != nil, let volume = move.ejectVolume else { return }
        _ = await Task.detached {
            Installer.cleanUp(
                volume: volume, images: mountedDiskImages(),
                eject: { try NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: $0)) },
                trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })
        }.value
    }

    /// Where the running app really is. macOS may run a downloaded app from a randomized read-only copy.
    private static func originalBundleURL() -> URL {
        let bundle = Bundle.main.bundleURL
        guard bundle.path.contains("/AppTranslocation/") else { return bundle }
        if let original = translocationOriginal(bundle) { return original }
        // The translocated copy is mounted from where the app was opened.
        var volume = statfs()
        guard statfs(bundle.path, &volume) == 0 else { return bundle }
        let source = withUnsafeBytes(of: volume.f_mntfromname) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        guard source.hasPrefix("/"), !source.contains("/AppTranslocation/") else { return bundle }
        let original = URL(fileURLWithPath: source)
        return original.pathExtension == "app" ? original : original.appendingPathComponent(bundle.lastPathComponent)
    }

    private typealias CreateOriginalPath =
        @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) ->
        Unmanaged<CFURL>?

    /// The Security framework's answer for a translocated app, when this macOS has the call.
    private static func translocationOriginal(_ url: URL) -> URL? {
        guard let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY) else {
            return nil
        }
        defer { dlclose(security) }
        guard let symbol = dlsym(security, "SecTranslocateCreateOriginalPathForURL") else { return nil }
        let create = unsafeBitCast(symbol, to: CreateOriginalPath.self)
        return create(url as CFURL, nil)?.takeRetainedValue() as URL?
    }

    /// The mounted disk images `hdiutil` lists; none when it can't say.
    nonisolated private static func mountedDiskImages() -> [DiskImage] {
        let hdiutil = Process()
        hdiutil.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        hdiutil.arguments = ["info", "-plist"]
        let output = Pipe()
        hdiutil.standardOutput = output
        hdiutil.standardError = FileHandle.nullDevice
        guard (try? hdiutil.run()) != nil else { return [] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        hdiutil.waitUntilExit()
        return hdiutil.terminationStatus == 0 ? DiskImage.parse(data) : []
    }
}
