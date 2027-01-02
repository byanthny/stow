# Privacy and recovery

## Local data

Stow stores its local setup in `~/Library/Application Support/Stow/`. `state.json` is a metadata index containing note links, window state, settings, pins, dismissals, the last connected login, accessory configurations, and cached pull-request metadata and expanded details. For up to 10 review conversations per pull request it keeps whether each is resolved and who commented last and when, never the comment text, and when you last saw each card's comments. For each cached pull request it also keeps the state of each reviewer's latest approving or rejecting review, up to 10, never the reviewer's name or the review's text. With Settings → Modules → **Keep pull requests you’ve reviewed** on, it also keeps when you last reviewed each of those pull requests and when its newest commit was made. It points to the current managed notes folder; note bodies are separate plaintext `<UUID>.md` files. New setups use `notes/`; restores can select a versioned `notes-<UUID>/` folder. A private `.stow.lock` file lets only one Stow process write a profile's data at a time. A separate `.stow-app.lock` decides whether a second launch hands over to the running copy.

## Profiles

The folder above is the first profile, named "Stow". Additional profiles live in `profiles/<UUID>/` inside it, each with its own `state.json`, notes, `.stow.lock`, and backups. A profile folder can hold an `identity.json` with its name, color, and optional icon. A small `profiles.json` index records profile order, which profiles were open at quit, display settings, the [update check](#update-check) setting, and Settings → General: whether the menu bar item shows and the quick-note shortcut; it holds no notes, cards, or account data. Open at login lives in macOS's Login Items, not in Stow's files. A `.stow-app.lock` file lets only one Stow process run at a time, and each profile has its own lock.

Profiles organize work; they are not a security boundary. Every profile lives in the same macOS account, and anything with access to that account can read all of them. Profile names, and the title line of each detached note, appear in window titles, which apps with screen-recording or accessibility access can read.

Deleting a profile moves its folder to the Trash, where it stays readable until you empty the Trash. Stow never deletes profile data outright.

A profile's backup contains only that profile, but it includes cached cards from every organization and user the account can see. Turn on Settings → Modules → **Keep only selected organizations on disk** to leave other organizations' cards out of the profile's files and future backups. Backups saved before you turned it on still contain them. Restoring a backup on another Mac can otherwise carry private pull-request titles there. Dismissals stay either way: `state.json` and backups keep each dismissed pull request's ID, which names its organization and repository, including other organizations'. Opening the profile in an older build of Stow turns the setting off.

Every profile uses the account `gh` is signed in as. If a refresh answers as a different account, Stow discards the result, pauses that profile's GitHub use, and asks before clearing its cached cards. A new profile, or a profile folder Stow has not seen before, starts with GitHub and accessories off.

Use Settings → Backup → **Show data folder**, Settings → Notes → **Open notes folder**, or a note's **Show Markdown file** action to reveal the relevant location. Do not manually rename managed note files. Private repository titles, comments, recent commit messages, branch names, note contents, and module settings can remain on disk, including in retained backups.

There is no analytics, telemetry, cloud sync, or Stow account. Notes are not sent to GitHub. Notes show Markdown as text and never fetch images or links. GitHub is off on a new installation until you choose **Use GitHub**; requests then use the existing GitHub CLI login. The [update check](#update-check), also off until you turn it on, is the only request Stow makes without `gh`. Opening a link launches the system browser. Stow currently supports `github.com` only.

The JSON index and Markdown files are not application-encrypted. New storage directories use owner-only permissions, and files are created owner-readable and owner-writable before receiving bytes. Existing directory permissions are preserved. System backups, other software with account access, external editors, and trusted accessories may still access local data.

Turning off GitHub hides cards and stops new refreshes without erasing the cache. If GitHub answers as a different account, the profile pauses and keeps the old cards marked stale; choosing **Use X here** clears that profile's cached cards, details, and dismissals, and personal notes and pins remain. Do not share the data folder or state index when reporting a problem.

## Update check

Settings → General → **Check for updates** is off until you turn it on, and applies to every profile. While it's on, Stow asks GitHub whether a newer version is out once a day, at launch or while it runs. Until one works, a check that fails is tried again within the hour, at the next launch, or when you turn the setting on again. **Check for updates…** in the Stow menu asks once whenever you choose it, even with the setting off.

Each check is one HTTPS `GET https://api.github.com/repos/byanthny/stow/releases?per_page=10`. Nothing is sent beyond the request itself: no cookies, credentials, token, or account, and it never uses `gh`. Its headers are fixed, so they name Stow but not its version, your macOS version, or your languages. Like any website, GitHub sees your IP address and the time of the request. Stow reads at most 1 MiB of the reply and shows a newer version as a notice on the board, with a link to that release's page: `https://github.com/byanthny/stow/releases/tag/` and its tag. Nothing is downloaded or installed.

Once the setting has been on, `profiles.json` also holds the time of the last check that worked, the newest release it found, the version of a dismissed notice, and whether a check has found a stable release. A check that fails, or one made with the setting off, saves nothing. Backups never carry the setting.

## Credentials and trusted code

Authenticate with `gh` outside Stow. Stow invokes the CLI directly, does not extract credentials, and does not persist a token. Process response bodies and stderr are not logged. Do not add logging of API payloads or environment variables.

The app is not sandboxed because it launches the external CLI. Bundled accessories are trusted in-process code; the SDK is not a permission boundary. Module configuration is opaque data and may contain private values. See [provider trust](providers.md#portability-and-trust).

## Secure notes

Secure notes are off until Settings → Notes → Secure notes turns them on; secure notes you already have stay either way. A secure note keeps its hidden text in the login Keychain as a generic password item for that profile and note, never synced. The link between a profile and its Keychain items stays on this Mac and isn't in backups. The note's Markdown file stays empty; the state file and backups hold only its title and expiry, and Markdown export leaves secure notes out. Make secure… moves a note's text into the Keychain and empties its Markdown file; backups made before then still hold the text. Make plain note… writes the text back into the note's file and removes it from the Keychain once that's saved. The text shows only when you click it. Copy marks the clipboard as concealed, so clipboard managers that follow that convention skip it, and clears it after a minute unless something else was copied. Deleting the note in Stow removes the Keychain item, and so does its expiry while its profile is open; in a closed profile the item stays until the profile next opens. Deleting its empty Markdown file doesn't: the note stays and Stow writes the file again. A profile moved to the Trash keeps its Keychain items, so putting its folder back brings the text back; a copy of the folder under another profile ID starts without it. Restoring a backup that lacks a secure note leaves that note's text in the Keychain. Versions before 1.0 were unsigned, so macOS may ask for Keychain access to each secure note the first time you open it after updating from one. Runs with synthetic state and the demo keep hidden text in memory only.

Settings → Notes → Hide note previews blurs folded notes on the board until the pointer rests on one, and leaves note text out of window titles and the menu bar.

## Backup and recovery

Backups are per profile. Use a profile's Settings → Backup → **Save backup…** for a portable `.stowbackup` containing that profile's notes and complete setup; it never holds the profile list or another profile. Note exports and full backups synchronize live edits first and are refused if synchronization fails. A full backup is plaintext and can include private cached PRs, account identifiers, and sensitive module configuration. It omits the `gh` location chosen on this Mac, a restore keeps this Mac's GitHub settings, and restored accessories start turned off. Markdown exports and appearance configs serve different purposes; see [notes, configs, and backups](portability.md).

Restore validates the backup, previews note and cached-PR counts, and asks before replacing current data. It saves a full pre-restore backup, writes a new private notes folder, then atomically publishes an index pointing to it. The previous notes folder and raw index are retained. A failed restore leaves the previous setup untouched. Reopen notes in external editors after restoring; an old file URL points to a retained backup folder that is no longer watched.

For a manual filesystem backup, quit Stow and copy the entire Application Support `Stow` folder, including the index, its referenced notes folder, retained backups, and the `profiles/` folder that holds every other profile. Do not restore `state.json` alone: the current index contains no note bodies and may point to another folder. Prefer the app's `.stowbackup` restore action for transferring a complete setup.

The first save of a legacy JSON setup migrates note bodies into Markdown and preserves a private copy of the old JSON. Damaged, unreadable, or unsupported state blocks ordinary replacement writes. A profile whose notes folder is missing, or was replaced by one that lacks some of its notes, doesn't open either: put the folder back and reopen Stow. Explicit recovery copies the index to a backup. If the index can be read, it keeps the settings, secure notes, and every note whose file can be read, and moves files that can't be read into a backup folder. Otherwise it moves the index and the notes folder to backups and starts fresh; it does not repair or import those backups. Keep all migration, recovery, and pre-restore copies private.

If saving fails, keep Stow open to retain edits and check disk space and folder access. Choose **Keep open** on quit unless you intend to discard unsaved changes. Do not delete the data folder as routine troubleshooting.

## Repository hygiene

Use synthetic fixtures and screenshots. Keep real notes, API responses, internal domains, network addresses, credentials, machine paths, logs, and local state out of commits and CI uploads. CI scans full fetched history and the working tree with redacted Gitleaks output. A clean scan complements review; it does not prove every file is safe to publish.
