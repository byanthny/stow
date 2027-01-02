#if DEBUG
    import AppKit
    import StowCore
    import StowSampleExtension

    extension AppDelegate {
        /// Exercises only synthetic state in a caller-selected directory; never touches the normal data folder.
        func runSmokeTest() async {
            var checks: [String: Bool] = [:]
            let directory = store.stateURL.deletingLastPathComponent()
            // The launch holds the data folder's instance lock and the open profile's lock while it runs.
            checks["launchHoldsLocks"] =
                isHeld(StateLock.acquire(named: StateLock.instanceFilename, in: directory))
                && isHeld(StateLock.acquire(forStateAt: store.stateURL))
            try? await Task.sleep(for: .milliseconds(500))
            // README captures use this same fresh synthetic state, before any acceptance mutations.
            store.toggleSection(BoardLayout.Section.waiting.rawValue)
            try? await Task.sleep(for: .milliseconds(250))
            capture(board.contentView, to: directory.appendingPathComponent("board.png"))
            showSettings()
            try? await Task.sleep(for: .milliseconds(250))
            let settings = NSApp.windows.first { $0.title == "Stow settings" }
            capture(settings?.contentView, to: directory.appendingPathComponent("settings.png"))
            // A search for Appearance shows only that part.
            settings?.makeFirstResponder(firstField(in: settings?.contentView))
            (settings?.firstResponder as? NSTextView)?.insertText(
                "Appearance", replacementRange: NSRange(location: NSNotFound, length: 0))
            try? await Task.sleep(for: .milliseconds(250))
            capture(settings?.contentView, to: directory.appendingPathComponent("appearance.png"))
            settings?.close()
            await capturePanels(to: directory.appendingPathComponent("panels.png"))
            store.toggleSection(BoardLayout.Section.waiting.rawValue)
            let noteID = store.addNote("# Smoke note\n\n- **bold**\n- `code`\n\n[link](https://example.com)")
            store.editNote(noteID, markdown: "# Last keystroke\n\n**Saved before quit.**")
            checks["lastEditFlushed"] = await store.flush()
            store.detachNote(noteID)
            checks["detachedWindowCreated"] = noteWindows[noteID] != nil && store.note(noteID)?.isDetached == true
            noteWindows[noteID]?.performClose(nil)
            checks["closePreservesNote"] = store.note(noteID) != nil && store.note(noteID)?.isDetached == false
            store.detachNote(noteID)
            store.toggleAlwaysOnTop(noteID)
            checks["independentWindowLevel"] = noteWindows[noteID]?.level == .normal
            board.orderOut(nil)
            checks["notesRemainWhenBoardHidden"] = noteWindows[noteID]?.isVisible == true
            _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: true)
            checks["dockReopenShowsBoard"] = board.isVisible
            let count = store.notes.count
            store.pasteOutsideEditor("https://github.com/example/project/pull/42\nremember to check restoration")
            checks["pastePinsAndAddsNote"] =
                store.base.pins.contains { $0.number == 42 } && store.notes.count == count + 1
            store.toggleSample(noteID: noteID)
            await store.refreshAccessories()
            checks["optionalAccessory"] = !store.accessoryResults.isEmpty
            store.setGitHubEnabled(false)
            checks["notesOnly"] = !store.base.githubEnabled && store.note(noteID) != nil
            checks["persistedDetachedState"] = await store.flush()
            do {
                let saved = try await StateRepository(url: store.stateURL).load()
                checks["restartDataRestored"] =
                    saved.notes.first { $0.id == noteID }?.isDetached == true && saved.pins.contains { $0.number == 42 }
            } catch { checks["restartDataRestored"] = false }
            let temporary = store.addNote("delete this note")
            store.detachNote(temporary)
            store.deleteNote(temporary)
            checks["explicitDelete"] = store.note(temporary) == nil && noteWindows[temporary] == nil
            store.expandedItems.insert(
                ModuleItemKey(moduleID: GitHubModuleID.module, itemID: "github.com/example/desktop/27"))
            try? await Task.sleep(for: .milliseconds(800))
            if let content = board.contentView, let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)
            {
                content.cacheDisplay(in: content.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(
                    to: directory.appendingPathComponent("notes-only.png"))
            }
            if let content = noteWindows[noteID]?.contentView,
                let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)
            {
                content.cacheDisplay(in: content.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(
                    to: directory.appendingPathComponent("note.png"))
            }
            _ = await store.flush()
            // A single profile looks as it did before profiles: no index or identity file is written.
            checks["singleProfileWritesNoIndex"] =
                manager?.sessions.count == 1
                && [ProfileIndex.filename, ProfileIdentity.filename].allSatisfy {
                    !FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
                }
            let data = try? JSONSerialization.data(withJSONObject: checks, options: [.prettyPrinted, .sortedKeys])
            try? data?.write(to: directory.appendingPathComponent("smoke-results.json"))
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }

        /// The board with module panels, while Waiting is folded. Puts back every switch it turns.
        private func capturePanels(to url: URL) async {
            let frame = board.frame
            let linkedNote = store.notes.first { $0.link != nil }?.id
            let folded = [BoardLayout.Section.notes.rawValue, SyntheticModule.sectionID]
            store.setShowsModulePanels(true)
            store.setModule(SyntheticModule.id, on: true)
            await store.refreshModule(SyntheticModule.id)
            folded.forEach(store.toggleSection)
            linkedNote.map(store.toggleNoteExpanded)
            // Tall enough to show every section.
            board.setFrame(
                NSRect(x: frame.minX, y: frame.maxY - 900, width: frame.width, height: 900), display: true)
            try? await Task.sleep(for: .milliseconds(500))
            capture(board.contentView, to: url)
            board.setFrame(frame, display: true)
            linkedNote.map(store.toggleNoteExpanded)
            folded.forEach(store.toggleSection)
            store.setModule(SyntheticModule.id, on: false)
            store.setShowsModulePanels(false)
        }

        /// A second lock on the same file is refused even within one process, so a lock held here reads as held.
        private func isHeld(_ outcome: StateLock.Outcome) -> Bool {
            if case .heldByAnotherProcess = outcome { return true }
            return false
        }

        /// In Settings, the search.
        private func firstField(in view: NSView?) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for subview in view?.subviews ?? [] { if let field = firstField(in: subview) { return field } }
            return nil
        }

        private func capture(_ content: NSView?, to url: URL) {
            guard let content, let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
#endif
