# Notes, configs, and backups

Stow keeps live notes as Markdown, offers independent exports, and can back up the complete local setup. Settings can be shared as text.

## Live Markdown files

New setups store notes in `~/Library/Application Support/Stow/notes/<UUID>.md` as ordinary UTF-8 source, without added frontmatter. After a restore, the current folder can be a versioned `notes-<UUID>` folder. `state.json` points to that folder, indexes note metadata, and stores window, pull-request, appearance, and accessory settings without duplicating Markdown bodies.

Use **Open notes folder** in Settings or a note's **Show Markdown file** action to reveal the current location. Keep UUID filenames unchanged; do not manually rename files within a managed folder.

The first save of an older JSON-based setup migrates its notes to managed Markdown files and keeps a private backup of the old state. Keep that backup until you have checked the migrated notes.

You can edit a managed note in another editor. Stow reloads external changes. When it detects a conflict with unsaved edits, it preserves both versions as separate notes. This does not guarantee race-free behavior with an editor that writes concurrently without coordination.

Use Stow's import action for arbitrary external Markdown files instead of dropping them into the managed folder. Deleting a note in Stow removes both the note and its managed file. A clean external file deletion removes the note from Stow, unless the note is secure; pending unsaved changes are preserved instead of silently discarded.

## Import and export

- **Export Markdown…** saves one note as ordinary UTF-8 `.md` source, without adding Stow metadata.
- Bulk export creates a new folder with safe, unique filenames and never overwrites an existing folder.
- Secure notes are left out of exports, and a backup holds their titles, not their text, because that stays in this Mac's Keychain. Choose **Make plain note…** first to carry the text with you.
- Exports are independent copies. Stow does not watch the export folder or update those copies.
- Import creates new notes with new IDs and leaves source files unchanged. Every selected file must be valid UTF-8 and no larger than 8 MiB; all are validated before any notes are added.

Before exporting notes or saving a full backup, Stow synchronizes live edits. If saving fails, they have what Stow holds in memory, without edits made in other apps. If saved data needs recovery, they're refused. Markdown copies do not preserve window placement, a note's link or color, or accessory settings. Keep them private when their contents are private.

## Profiles

A backup, export, or import acts on the profile whose Settings window you use. A backup holds one profile's setup and never the profile list, names, or colors. Restoring replaces only that profile. The organization selection, grouping, order, and related settings travel in a backup with the board layout. A backup includes cached cards from every organization unless the profile keeps only its selected organizations on disk; see [privacy](privacy.md#profiles).

## Settings as text

Settings → **Backup** → **Settings as text** has your settings in one short `key = value` text, each with what it accepts and its default. **Copy** it, or **Export…** it as a `.conf` file. To use one, paste it into **Edit…** or choose **Import…**, check the list of what changes, and click **Apply**.

- A setting that isn't in the text stays as it is, so a few lines are enough to share one change.
- The theme is one setting: any theme line replaces the whole theme. A [theme config](appearance.md) works here too.
- A mistake names its line and changes nothing.
- It holds no notes, pull requests, accounts, organizations, profile names, or file locations. It does name the modules you added, with their choices.
- It never turns on GitHub, **Keep pull requests you’ve reviewed**, a module, an accessory, an update check, or opening at login. Turn those on yourself.
- A setting your Stow doesn't have is skipped and named, such as one of a module you haven't added.

Lines under **Every profile** change this Mac's menu bar item, quick note shortcut, and whether the profile's name always shows. The rest change only the profile whose Settings you use.

To share only colors and fonts, use the theme config under Settings → **Appearance**.

## Full backup and restore

**Save backup…** creates a versioned `.stowbackup` JSON snapshot containing note contents and the complete local setup: cached pull requests and details, pins, dismissals, settings, module configuration, appearance, and window state. It does not extract GitHub CLI credentials. Settings that describe the Mac rather than your setup stay local: a backup omits the chosen `gh` location, and a restore keeps this Mac's GitHub settings, so a backup from someone else cannot pick a program for Stow to run or turn GitHub on. **Hide note previews** and **Keep only selected organizations on disk** stay on if they're on here, the second with this profile's selection. Accessories keep their configuration but come back turned off.

Backups are plaintext and are not encrypted. They can contain private notes, repository details, account identifiers, and sensitive module settings. Store full backups, migration backups, and pre-restore backups privately; do not commit or publicly attach them. Saving a backup in a synced cloud folder is fine, but it stays plaintext there: the provider and anyone the folder is shared with can read it.

Restore validates format, version, and data, previews note and cached pull-request counts, and asks for confirmation because it replaces the current setup. It saves a full pre-restore `.stowbackup`, writes a new private `notes-<UUID>` folder, then atomically publishes the `state.json` index pointing to it. The previous folder and raw index are retained; a failed restore leaves the previous setup untouched, except that saved data that needed recovery is recovered first and stays recovered.

After restoring, reopen notes in external editors using **Show Markdown file**. An editor still pointing at the old folder is editing a retained backup, and those changes will not sync into the restored setup. Keep the pre-restore backup until you have checked the result.

For unreadable normal state, use the separate flow in [privacy and recovery](privacy.md). While saving fails, a backup or export has what Stow holds in memory, so make one if you can't fix the problem.

## Go back to 0.9

Stow 1.0 saves `state.json` in a newer format that 0.9 doesn't open. Do this before you open 0.9. If 0.9 already offers **Recover saved data…**, don't choose it: quit and follow these steps.

1. In Stow 1.0, in each profile, choose **Make plain note…** for each note you made secure since the update. It keeps only the hidden text, so add the title if you need it. Choose Settings → **Backup** → **Show data folder**, then quit Stow.
2. In each profile's folder, move `state.json` somewhere safe. Copy the newest `state.json.schema1-<UUID>.backup` and name the copy `state.json`. A profile made in 1.0 has no such file: only move its `state.json` away. Leave a profile you never opened in 1.0 as it is.
3. Put Stow 0.9 from [Releases](https://github.com/byanthny/stow/releases) in Applications and open it.

If you already recovered in 0.9, quit it. In each profile's folder, move away the new `state.json`, the new `notes` folder, and any `.schema1-` file newer than `state.json.backup-<UUID>`, and rename both `.backup-<UUID>` items back to `state.json` and `notes`. Then put Stow 1.0 back and start at step 1.

Notes come from their files, so what you wrote or deleted since the update stays that way. Settings, pins, links, colors, and window places go back to how they were. A secure note you deleted or made plain since the update comes back empty; delete it. If you restored a backup since the update, the notes from before that restore come back instead, and the newer ones stay in the `notes-<UUID>` folder. 0.9 can't restore a backup saved in 1.0.

## Limits

Only managed note files are live. Exported notes and configs remain copies; full backups are snapshots, not merges. Stow doesn't sync between devices, and its notes folder can't be moved elsewhere.
