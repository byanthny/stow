# Verification

Record the toolchain, macOS version, commands, and observed result for each validation run. Keep logs and screenshots local, using synthetic data. Do not publish real state or API responses.

## Automated checks

```sh
./scripts/test.sh
./scripts/accessibility.sh
./scripts/measure.sh
./scripts/build.sh Debug
./scripts/build.sh Release
./scripts/package.sh
```

The package suite covers classification, paste parsing, persistence and recovery, cache reconciliation, mocked GitHub pagination and partial responses, refresh coordination, and the module and accessory contracts, limits, and cancellation. The test script also runs hosted app tests through the Stow scheme with local ad-hoc signing. The app detects the test host before normal startup so these tests cannot load the normal state folder. Builds check compilation of the native app. Packaging verifies the ad-hoc signature and both executable architectures, strips build-machine debug paths before signing, then emits a ZIP checksum. None of these checks establishes a real-account GitHub flow or complete UI acceptance.

`scripts/measure.sh` builds the Debug app with `-O`, opens it in front on a new synthetic folder with `--stow-demo-load 30,20`, waits 60 seconds idle, then samples `top`, `footprint`, and `scripts/usage.swift` (`proc_pid_rusage` CPU, wakeups, and footprint) over 3 minutes, so each run holds three of the once-a-minute age updates, and prints the figures. It then runs the hosted typing tests in `AppTests/TypingMeasureTests.swift` the same way, with `STOW_MEASURE=1` so they are skipped in other runs, and prints each average. `--skip-tests` leaves the tests out. It reads no credentials and runs no `gh`.

`scripts/accessibility.sh` runs Xcode's accessibility audit (`performAccessibilityAudit()`) through the `StowUITests` scheme. It launches the Debug app with `--stow-testing-state <temporary folder> --stow-demo` and audits the board with one pull request and one note open, a detached note, and Settings. It also clicks GitHub's switch in Settings and its row's title, to check that one click changes the setting once. The audit checks contrast, element descriptions, hit regions, clipped text, traits, press actions, and parent/child structure. A hosted test can't do this, because SwiftUI builds its accessibility tree only for a connected assistive app. UI automation needs Automation Mode, which macOS may ask an administrator to approve, and the test moves the pointer while it runs. Two elements outside Stow's views are exempt: the virtual Touch Bar that UI testing adds, and a group that macOS 26 nests inside the titlebar zoom button. Contrast is measured from screen pixels. On a 1x display, such as a non-Retina external monitor, small anti-aliased text measures lower and passes or fails with its letters, so contrast issues are logged there without failing; Retina runs enforce them. Run it on a Mac before a release and after UI changes. The audit can't judge reading order, label wording, or keyboard flow, so the manual keyboard and VoiceOver checks still apply.

CI uses Xcode 16.4 on `macos-15`, runs package and hosted Debug app tests, and builds universal Release. The hosted test step already builds Debug, so a duplicate Debug build is omitted. Hosted tests use ad-hoc signing without a development team or signing credential. A Linux job scans history and files with Gitleaks 8.30.1. Native checks run after it only for code, project, dependency, script, or workflow changes, plus explicit manual runs. Push builds cover `main`; feature branches run through their PR, avoiding duplicate push/PR builds. It does not sign for distribution, notarize, authenticate with GitHub as a user, or upload app data. CI doesn't run the accessibility audit; it's a local check before a release. A separate `release` workflow builds the unsigned DMG for each published release and attaches it with its SHA-256 and a build provenance attestation.

## Manual acceptance

- Start with synthetic state. Create, edit, detach, close, reopen, and explicitly delete notes. Verify selection, undo, copy/paste, Markdown styling while typing, Command-click links, a long note growing while you type in it and shrinking after a click elsewhere, the note header's color, export, and delete buttons, **Show Markdown file** in its ⋯ menu, and the last edit after quit and restart. Collapse and expand Notes like the other sections, open Settings over a pinned board, pin a card past the first three in a section, and check repository colors and check icons in a light and a dark theme.
- The board's and each detached note's headers share the title bar row with the window buttons. Drag each window by the header's empty space, and double-click there to zoom or minimize as the system's title bar setting says. Click **Start typing a note…** and type: the note stays. Start another and leave it empty, then open a different note or press **+**: the empty one goes away. Pin, add a personal note to, and dismiss a card from its icons.
- Keep multiple detached notes open. Change each note’s always-on-top setting. Hide and reopen the board through the Dock and Command-0. Confirm window restoration on one display and after disconnecting another display.
- Disable GitHub and verify notes-only use. Test missing `gh`, authentication failure, offline refresh, inaccessible pins, rate limits, partial responses, and an account switch. Preserve cached content and keep incomplete readiness conservative.
- With a deliberately authorized test account, verify authored PRs, direct review requests, pin/dismiss/restore, lazy details, and browser links against GitHub. Turn on Settings → Modules → Keep pull requests you’ve reviewed: pull requests you reviewed show as Watching, one with a newer commit says “Updated since your review”, and turning it off removes the unpinned ones at the next refresh. Use synthetic repositories for shareable evidence.
- Quit and relaunch without a network. Saved cards still show, each with a clock, and none says “Ready to merge” until a refresh works.
- Enable the sample on the board and one note. Disable each while refreshing. Confirm other content remains usable and unavailable module settings survive restart.
- Edit a managed Markdown file in another editor, including an atomic save; verify source reload, detected conflict copies, clean external deletion, and immediate quit. Export notes and a full backup; restore into disposable state and check the retained old folder, restored windows, pins, and appearance. Reopen external-editor files after restoration.
- In a disposable state directory, test corrupt and unsupported state. Confirm writes stay blocked, explicit recovery creates a backup, and failed recovery preserves the original. Test an unwritable destination without changing normal user storage.
- Check keyboard navigation, VoiceOver labels, text scaling, contrast, a 320-point board width, and a 260-point detached note width.
- Verify appearance changes, theme import/export, opacity, Reduce transparency, and text-editing preservation using the [appearance checklist](appearance.md#manual-checks). Collapse and expand Needs you and Waiting, then relaunch to check persistence. Check that a pinned pull request from someone else sits in Watching, that merged and closed pull requests sit in the folded Merged section, that merged ones have a purple outline and approved ones a green one, and that Settings → Modules → Keep merged and closed takes them off at the chosen time. Move Merged, open it, and relaunch: its place and state should stay. In Settings → Board, reorder sections and change the cards shown before Show more. Collapse Notes, then create a note: Notes should expand again. Scroll a long board and confirm section titles stay pinned. Open and close several board notes, check the start-collapsed setting, and pop a note out from its row: the row keeps its two lines, with the linked pull request and "Edited" age, and the note's window has a top edge like the board's. Sections, board notes and card details should open and close with a short, smooth animation, and at once with Reduce Motion on. Type in a board note, then switch to another app: it should shrink, and grow again with its cursor when you come back.
- Profiles, with synthetic state and at least three profiles. Run each check in one profile and then another, and record what you see.
  - Several profiles on screen: boards and detached notes from different profiles stay separate, each shows its own name, color, and icon, and nothing from one profile appears in another.
  - Create: choose **New profile…** from the File menu, the Dock menu, the board's profile menu, and Settings → Profiles. The sheet asks for a name and a color and shows a message for an empty name or one another profile uses. The new profile opens empty, with GitHub off.
  - Rename, recolor, and choose an icon in Settings → Profiles. A new name saves on Return or when the field loses focus, and window titles and menus follow; an empty or duplicate name shows a message and the field goes back to the saved name. A color from the well tints the board header's profile icon. The icon picker takes a symbol from its grid, any SF Symbol name, a single emoji, or **None**, and refuses an unknown symbol name or more than one emoji. Relaunch and confirm all three stay.
  - Reorder: the up and down buttons move a profile, are disabled at the ends of the list, and appear only with more than one profile. The Dock menu, the Profiles menu, and ⌃⌥1 to ⌃⌥9 follow the new order after a relaunch too.
  - Hide and show: hide a profile and confirm its board and detached notes disappear together without minimizing into the Dock, then show it and confirm the same frames and window levels. Repeat with **Keep always-on-top notes visible when hiding** off and on; with it on, always-on-top notes stay until you minimize or close them. Hidden profiles should not poll GitHub, and showing one refreshes it.
  - Close and reopen: close a profile, check its windows and refreshes stop, reopen it, and confirm its board and detached notes return. Close the last open profile, then click the Dock icon to reopen the most recently active one.
  - Switching by keyboard: ⌃⌥1 to ⌃⌥9 switch to that position, and ⌃⌥] and ⌃⌥[ move to the next and previous profile, wrapping. Check them with the board focused, while a note's text view has focus, and with a non-US keyboard layout. Confirm they work only while Stow is the active app. Repeat with **Hide when switching away** on and off, and with Reduce Motion on. A switch should be immediate.
  - Menus: the Dock menu lists every profile with its state, switches, and offers **New profile…**; with one profile it offers only **New profile…**. The Profiles menu in the menu bar appears once a second profile exists, or with **Always show profile name** on, and lists every profile with Next profile and Previous profile; with one profile and the setting off, it and its shortcuts are gone. The Window menu tells windows apart by profile name. New note, Refresh board, Settings…, and Show board name the profile when more than one exists.
  - Board profile menu: click the profile icon in a board's header. With several profiles it lists the other profiles with their state, then **Hide profile**, **Close profile**, **New profile…**, and **Profile settings…**; with one profile it offers only the last two. Choosing another profile switches to it and hides this one unless **Hide when switching away** is off. Each item acts on that board's profile.
  - VoiceOver: the profile icon button, the profile menu, the organization filter, window titles ("Work", a note's title with "— Work", "Work settings"), and the account-mismatch banner read clearly and the color is never the only cue.
  - Window restoration: quit with some profiles visible, some hidden, and one closed, relaunch, and confirm each returns as it was. If none was visible, the most recently active profile shows. Then change which profiles are visible, hidden, and closed, force quit, and relaunch: each profile returns as it was at the last normal quit, not at the force quit, because Stow records the open profiles only while quitting (`recordSession` runs only from `prepareToQuit`).
  - Delete: **Delete…** asks "Delete <name>?" with **Move to Trash** and **Cancel**. Cancel changes nothing; Move to Trash closes the profile and moves its folder to the Trash. With only one profile, Settings shows no **Delete…** button. Deleting a profile another process holds is refused. In Finder, Put Back returns it, and Stow lists it again when it comes forward, with GitHub and accessories off. Close a profile and move its folder to the Trash in Finder. With Stow in the background, choose that profile from the Dock menu: Stow says it can't find it, drops it from its menus, and leaves no folder behind. Bringing Stow forward first reloads the list, so the profile is already gone from the menus and this message doesn't appear. Also delete the first profile and check it moves to `profiles/<id>/` first.
  - Second launch: start Stow, launch a second copy, and confirm it exits at once and brings the running copy forward without changing any profile's `state.json`.
  - Older build: with the first profile in the data folder, open it in an older build while the new build is running and confirm the new build leaves that profile closed with a message; other profiles open normally.
  - Index: corrupt `profiles.json` in a disposable folder and confirm every profile is still found, the index is preserved, and **Reset profile list** moves it to a backup first.
- Organizations, with synthetic pull requests from at least three owners: the organization filter appears only with more than one owner or an active selection, counts exclude dismissed cards, **Add organization…** works, selection survives restart, and pins stay visible. Confirm warnings, incomplete-data messages, and readiness do not change with the selection. Check **Group pull requests by** set to Organization, **Organization order**, **Keep only selected organizations on disk** (look at `state.json` and a new backup), and **Hide notes linked to hidden organizations**.
- **Group pull requests by** set to Repository, with synthetic pull requests from at least three repositories: each section shows a heading with the repository's name in its own color and its count, and **Organization order** orders them.
- Modules, in a disposable profile with GitHub off: turn on **Sample cards** under Settings → **Modules** and check its section appears with three cards. Change how many it shows, choose **Refresh board** (⌘R), then turn it off: the section goes, and turning it on again keeps the number. With every module off, the board shows only notes.
- Telling modules apart, with **Sample cards** and synthetic pull requests: turn on **Panels behind modules** and **Module icons** in Settings → **Modules**, in a light and a dark theme and with a translucent background. Scroll a long section under its pinned header and collapse one: each panel keeps its full width and rounded corners, and no card shows through. Cards and the notes under them share their panel's color. Pick a panel and a card color for one module: only that module changes, **Reset** brings the first colors back, and **Copy config** includes what you picked. Open a module in its own window from the arrow on its section's name, from the context menu, and with VoiceOver's actions. Its sections, the notes under its cards, and for GitHub the organization filter move there, and one line stays on the board. Close the window and the sections return. Relaunch, hide and show the profile, and turn the module off and on with its window open: the window follows and keeps its place and **Always on top**.
- Secure notes, in a disposable profile with **Secure notes** on in Settings → Notes: make one from the lock beside the composer and one from **File → New secure note…**, and turn a plain note secure and back from its ⋯ menu. Check the note's Markdown file is empty while it's secure, the open note and its row show a lock and its title, the text hides again when Stow isn't in front, and **Copy** clears the clipboard after a minute. Relaunch and confirm the text still shows. Turn the setting off: existing secure notes stay and can still be opened. Delete one and check its "Stow secure note" item leaves Keychain Access. After installing a newer unsigned build, check what macOS asks before the text shows.
- **Hide note previews**: folded notes blur until the pointer rests on one, window titles and the menu bar item say "Note", and VoiceOver reads "Note, preview hidden".
- Review comments, with synthetic or authorized pull requests: a card shows a speech bubble with its unresolved conversation count, and a dot once someone else comments after you last expanded the card or opened it on GitHub. A card seen for the first time shows no dot. Cards with more than 10 conversations, stale cards, and cards GitHub couldn't read show no count, never 0. VoiceOver reads the count as part of the card's status line, such as "2 unresolved conversations, 1 new comment". An expanded card shows the latest comment's author and age.
- Move to Applications, with a Release DMG from this repository's Releases or one made like it: open Stow from the disk image, choose **Move to Applications** with the eject box ticked, and confirm Stow reopens from Applications with your notes, the disk image is ejected, and only that `Stow-*.dmg` is in the Trash. Repeat with the box unticked (the disk image stays), from Downloads (the app moves), with an older Stow already in Applications (it goes to the Trash), with **Not Now** and **Don't ask again**, and as a standard user (a message instead of the offer). Debug builds never offer it.
- Settings search: opening Settings puts the cursor nowhere, **Command-F** moves it to the search, and Escape clears the text. Type "hide": only matching settings show, each under where it belongs, and they work in place without leaving the list. With GitHub off, "organization" finds its settings turned off with "Turn on GitHub to use this." With VoiceOver, section titles read as headings and each checkbox reads its own title.
- Settings as text, in a disposable profile: under Settings → **Backup**, export the settings, change a few in each part of Settings, and import the file. The editor lists what changes, **Apply** puts them back, and a wrong value names its line and changes nothing. Check that modules that were off stay off.
- Going back to 0.9, in a disposable folder: follow the [steps](portability.md#go-back-to-09) and check that notes written since are there.
- Updates: on a new installation, Settings → General → **Check for updates** is off and Stow sends nothing to `api.github.com`; watch with a network monitor. **Check for updates…** in the Stow menu says "Stow is up to date", offers a newer release, or explains a failure while offline. To see a notice, run a Debug build with a lower `MARKETING_VERSION`, turn the setting on, and confirm "Stow X is available" on every board, **View** opening the release page, and a dismissal lasting until a newer release. A relaunch within a day sends no request.
- Account mismatch: with a stubbed `gh` answering as a second login, confirm the profile pauses with the banner, keeps its cards marked stale, and fetches no details; **Use X here** clears that profile's cards, details, and dismissals and keeps pins and notes.
- Run on macOS 14 and a current macOS version. A newer build host does not prove minimum-version runtime behavior. Test Intel hardware when available; a universal binary alone does not prove its runtime behavior.

## Evidence

Current counts, at 0.9.0: `./scripts/test.sh` runs 759 tests. The package suite in `Tests/` has 408 XCTest and 119 Swift Testing cases, and the hosted app suite in `AppTests/` has 232 XCTest cases, 4 of which measure typing and run only with `STOW_MEASURE=1`. The Debug smoke test (`--stow-testing-state <new empty folder> --stow-demo --stow-smoke-test`) writes 14 checks. Dated entries below give the counts of their own run.

Release 0.9.0 validation on 2027-01-01, macOS 26.5 (Apple M3), Xcode 26.6:

- `swift test` passed: 408 XCTest and 119 Swift Testing cases. New coverage: GitHub's cards drawn through the module system, a board held to its limits, a bad detail link losing only the link, a pull request saved twice showing once, pinned cards and those that need you staying past 1,000, module windows, panels, and colors in saved state, panel colors keeping text readable, search words in Settings, a missing notes folder that comes back empty or file by file keeping every note, a secure note whose file was deleted staying, and its text staying in the file until the index says the note is secure.
- The hosted tests ran on GitHub's `macos-15` runner with Xcode 16.4 through `ci.yml`, before the notes folder fix and its two package tests: `./scripts/test.sh` passed with 406 XCTest and 119 Swift Testing cases in the package and 232 hosted cases, including overlapping refreshes, a note made plain whose save fails, a module in its own window, the Settings search, and the module switches, with the 4 typing measurements skipped, and the universal Release build succeeded.
- `./scripts/build.sh Debug` and `./scripts/build.sh Release` reported BUILD SUCCEEDED, and the Debug app is labeled 0.9.0 build 12.
- The Debug smoke test, labeled 0.9.0 build 12, against a new synthetic folder exited 0 and wrote 14 checks, all true. A second run, on the final code and with the board and panels captured at one size, did the same. Its pictures of the board, panels, and a Settings search were each looked at: the board is in the README, the panels are in `docs/modules.md`, and the search is in `docs/appearance.md`.
- `./scripts/accessibility.sh` passed the board and detached note audits and failed the Settings audit on two parent/child mismatches: SwiftUI's switch, used for GitHub and Sample cards, left a second, unnamed switch that the page didn't list. Those two are now AppKit switches, a change only Settings draws, so the other two audits weren't run again. With the switches as they are now, the Settings audit and a new click test passed: a click on GitHub's switch changes it once, a second click changes it back, and a click on the row's title changes it once.
- Not run: keyboard and VoiceOver checks of the new Settings page, module windows, and panels, a refresh against a real account, `./scripts/measure.sh`, `./scripts/package.sh`, and an Intel run.

Release 0.8.0 validation on 2026-12-29, macOS 26.5 (Apple M3), Xcode 26.6:

- `swift test` passed: 360 XCTest and 90 Swift Testing cases. New coverage: grouping by repository, a secure note saving only its title and expiry, its Keychain name staying out of backups, Markdown export leaving secure notes out, text another app writes into a secure note's file kept as a plain note, text adopted from outside never coming back once a note is secure, and the new settings starting off.
- The hosted tests ran on GitHub's `macos-15` runner with Xcode 16.4 through `ci.yml`, so they didn't take over the screen of a Mac in use: `./scripts/test.sh` passed with 360 XCTest and 90 Swift Testing cases in the package and 201 hosted cases, including turning a note secure and back, a failed Keychain write leaving the note as it was, expiry, the clipboard clearing, and hidden previews, with the 4 typing measurements skipped, and the universal Release build succeeded. Hosted tests keep secrets in memory, not in the Keychain.
- `./scripts/build.sh Debug` and `./scripts/build.sh Release` reported BUILD SUCCEEDED, and both apps are labeled 0.8.0 build 11.
- The owner tried the Debug app by hand on 2026-12-24 and 2026-12-29. The first pass led to the secure notes setting, converting notes, and hidden previews; the second to the title on an open secure note and clearer wording.
- Not run: the Debug smoke test, `./scripts/accessibility.sh`, keyboard and VoiceOver checks of the new controls, Keychain access after updating to a newer unsigned build, `./scripts/package.sh`, and an Intel run.

Release 0.7.0 validation on 2026-12-14, again on 2026-12-22 after the owner's first hands-on pass, macOS 26.5 (Apple M3), Xcode 26.6:

- `swift test` passed: 346 XCTest and 90 Swift Testing cases. New coverage: note colors and their contrast on every theme, checklist parsing, counting, toggling and Return outside fenced code, Return continuing bullets and numbered lists, keeping a bullet typed on its own, and ending a list only on an empty item under another, `[]` typed at a line start becoming `- [ ] `, the checklists switch on unless saved off, desktop settings in `profiles.json`, the quick-note shortcut, and an approval counting only when it reviewed the head commit.
- The hosted tests ran on GitHub's `macos-15` runner with Xcode 16.4 through `ci.yml`, so they didn't take over the screen of a Mac in use: `./scripts/test.sh` passed with 346 XCTest and 90 Swift Testing cases in the package and 188 hosted cases, including lists and boxes typed with key presses and Return with an inline prediction showing, with the 4 typing measurements skipped, and the universal Release build succeeded.
- `./scripts/build.sh Debug` and `./scripts/build.sh Release` reported BUILD SUCCEEDED, and the Debug app is labeled 0.7.0 build 10.
- The owner tried the Debug app by hand on 2026-12-22; this run follows the changes it asked for: checklists on by default, Return continuing lists, `[]` making a box, and the colors as a row behind a palette button in the note's header, with **Show Markdown file** moved into the ⋯ menu.
- Not run: the Debug smoke test, `./scripts/accessibility.sh`, the owner's hands-on pass, undo of the checklist commands by hand (hosted runs can't close an undo group), typing measurements with checklists on, `./scripts/package.sh`, and an Intel run.

Release 0.6.0 validation on 2026-12-14, macOS 26.5 (Apple M3), Xcode 26.6:

- `./scripts/release.sh 0.6.0` ran `./scripts/test.sh`, which passed: 321 XCTest and 90 Swift Testing cases in the package, and 176 hosted cases with the 4 typing measurements skipped. New coverage: note links, note placement under cards and note order, the Watching and Merged sections and their saved order, the search and setting for pull requests you've reviewed, and the approved outline counting only approvals of the head commit.
- `./scripts/build.sh Debug` and `./scripts/build.sh Release` reported BUILD SUCCEEDED, and the Debug smoke test, labeled 0.6.0 build 9, against a new synthetic folder exited 0 and wrote 14 checks, all true.
- `./scripts/accessibility.sh` passed all three audits (board, detached note, and Settings) in 24 seconds of test time.
- The owner tried the Debug app by hand on 2026-12-14.
- Not run: keyboard and VoiceOver checks of the new note menus and the Watching and Merged sections, a refresh against a real account, `./scripts/package.sh`, and an Intel run.

Release 0.5.0 validation on 2026-12-03, macOS 26.5 (Apple silicon), Xcode 26.6:

- `./scripts/release.sh 0.5.0` ran `./scripts/test.sh`, which passed: 281 XCTest and 81 Swift Testing cases in the package, and 170 hosted cases with the 4 typing measurements skipped. New coverage: the move to Applications (location for each case, `hdiutil` output, copying and moving, a failed move put back, cleanup only after an eject and only for a Stow download, launch arguments, waiting for a process), a removed note's view and edits, an age counted once, the age cache free while a value is used, and a popped-out note's board row.
- `./scripts/build.sh Debug` and `./scripts/build.sh Release` reported BUILD SUCCEEDED, and the Debug smoke test wrote 14 passing checks.
- Hands-on with the Debug app and synthetic demo state: the board profile menu, keyboard navigation, VoiceOver labels, and the expand and collapse animations looked right. A popped-out note's top edge matches the board's, and its board row keeps two lines.
- `NSWorkspace.unmountAndEjectDevice` ejected a synthetic `Stow-9.9.9.dmg` volume, and `hdiutil info -plist` listed its image path and mount point as the parser expects.
- Not run: the move to Applications from a downloaded Release DMG, `./scripts/accessibility.sh`, and Reduce Motion beyond a quick look.

Release 0.4.1 validation on 2026-12-02, macOS 26.5 (Apple silicon), Xcode 26.6, with the review-request search asking for 25 pull requests a page:

- `./scripts/release.sh 0.4.1` ran `./scripts/test.sh`, which passed: 260 XCTest and 79 Swift Testing cases in the package, and 163 hosted cases with the 4 typing measurements skipped. New coverage: the search follows 12 pages of 25 and stays complete, which failed before the change, and a failed second search page keeps the first page's card and leaves the refresh incomplete.
- `./scripts/build.sh Debug` reported BUILD SUCCEEDED.
- The organization selection surviving quit and relaunch, which the 0.4.0 hands-on pass couldn't confirm, was retested: a temporary hosted test chose an organization from the menu, changed grouping and order, ran the quit save, and opened the folder again, and the selection, settings, and menu value came back. The Debug app also kept a saved selection through launch. No bug was found, and the temporary test wasn't kept.
- Not run: `./scripts/accessibility.sh` (no UI change), keyboard navigation, VoiceOver, the profile menus by hand, and a refresh against a real account with more than 25 review requests.

Release 0.4.0 validation on 2026-11-17, macOS 26.5 (Apple silicon), Xcode 26.6, with the note models, the background-task and cleanup changes, and the idle changes merged:

- `./scripts/release.sh 0.4.0` ran `./scripts/test.sh`, which passed: 260 XCTest and 77 Swift Testing cases in the package, and 163 hosted cases with the 4 typing measurements skipped. New coverage includes which views a note edit, a window move and a refresh redraw, a scripted series of edits giving the same saved state as before the note models, a note added from the board scrolling into view, background loops ending with their store, refreshes cancelled when a profile stops, Stow's own note writes starting no merge while outside edits still do, the text height cache, the shared minute clock, and the private file, color and alert helpers.
- An earlier full run on the same code failed one hosted test once: a key typed on the Mac during the run reached a focused test editor. Its rerun passed. Hosted tests take keyboard focus, so leave the Mac alone while they run.
- `./scripts/build.sh Debug` and `./scripts/build.sh Release` both reported BUILD SUCCEEDED.
- The Debug smoke test, labeled 0.4.0 build 6, against a new synthetic folder exited 0 and wrote 14 checks, all true.
- On 2026-11-18 the `acceptance` workflow ([run 44209412387](https://github.com/byanthny/stow/actions/runs/44209412387)) built the universal Debug app at the release head and passed all 14 smoke checks on a `macos-15-intel` runner: macOS 15.7.9, x86_64. This is automated runtime evidence for Intel, not a hands-on check.

Release checks on 2026-12-01 and 2026-12-02, macOS 26.5 (Apple silicon, built-in Retina display), Xcode 26.6, after menus and Settings started calling repository owners organizations:

- `./scripts/test.sh` passed: 260 XCTest and 77 Swift Testing cases in the package, and 163 hosted cases with the 4 typing measurements skipped. `./scripts/build.sh Debug` reported BUILD SUCCEEDED. Before the rename, the Debug smoke test against a new synthetic folder wrote 14 checks, all true.
- `./scripts/accessibility.sh` passed before and after the rename: the board, detached note, and Settings audits, 3 tests with 0 failures, on a 2x display, so contrast was enforced. A first attempt timed out after 60 seconds waiting for Automation Mode approval.
- Hands-on, with the Debug app and synthetic state holding three owners and neutral and skipped checks: neutral and skipped checks showed the muted minus symbol, and the owner checked the Organizations menu (items, counts, selection, **Add organization…**) and the renamed Settings → Board items.
- Not run: keyboard navigation, VoiceOver, the board profile menu and the other profile menus by hand, and the rest of the manual checks above. The selection surviving a relaunch wasn't checked by hand; a hosted test checks that it saves.

Resources at 0.4.0 on 2026-11-15, macOS 26.5, Apple silicon (M3), Xcode 26.6, measured back to back with the 0.3.1 baseline and the same load. Typing comes from two full `./scripts/measure.sh` runs of each build. Idle comes from three `./scripts/measure.sh --skip-tests` runs of each, after the script moved to a 3-minute window: ages update once a minute, and the earlier 50-second window caught one update or none depending on when it started.

| Typing 50 characters | 4 KB note | 46 KB note | 100 KB note | Short note, board and 5 note windows open |
| --- | --- | --- | --- | --- |
| 0.3.1, run 1 | 0.234 s | 0.698 s | 1.452 s | 0.405 s |
| 0.3.1, run 2 | 0.147 s | 0.688 s | 1.430 s | 0.405 s |
| 0.4.0, run 1 | 0.135 s | 0.676 s | 1.382 s | 0.098 s |
| 0.4.0, run 2 | 0.137 s | 0.674 s | 1.369 s | 0.103 s |

| Idle over 180 s | CPU, `top` mean / max | CPU, `proc_pid_rusage` | Interrupt wakeups | Phys footprint |
| --- | --- | --- | --- | --- |
| 0.3.1, run 1 | 0.04% / 0.20% | 0.0525% (94.4 ms) | 0.11/s | 41.3 MB |
| 0.3.1, run 2 | 0.03% / 0.20% | 0.0411% (73.9 ms) | 0.11/s | 41.2 MB |
| 0.3.1, run 3 | 0.02% / 0.20% | 0.0330% (59.4 ms) | 0.11/s | 41.4 MB |
| 0.4.0, run 1 | 0.10% / 0.70% | 0.1209% (217.7 ms) | 0.11/s | 41.3 MB |
| 0.4.0, run 2 | 0.02% / 0.20% | 0.0369% (66.3 ms) | 0.08/s | 41.4 MB |
| 0.4.0, run 3 | 0.02% / 0.20% | 0.0404% (72.8 ms) | 0.08/s | 41.3 MB |

- Typing in a short note with the board and 5 note windows open now costs about 0.1 s for 50 keys, a quarter of 0.3.1's 0.4 s: each note is its own observed model, so a key redraws only that note. Long notes are about 4% faster. The first 0.3.1 run's 4 KB time was slower than every other run and reads as noise.
- Idle stays where it was, near 0.04% CPU: about 25 ms a minute. In a 70-second `sample` of the idle app, the only main-thread work was the minute's redraw of the ages. Interrupt wakeups went from 0.11 to 0.08 per second. The first 0.4.0 idle run overlapped a rise in the Mac's load average, from 2.1 to 4.4, and reads as noise. Memory is unchanged at 41 MB.

Resource baseline at 0.3.1 on 2026-11-14, macOS 26.5, Apple silicon (M3), Xcode 26.6, from `./scripts/measure.sh` twice in a row:

- Load: 30 pull request cards, 20 notes with one of 46 KB, 5 note windows open, GitHub off, the board in front.
- Method: the Debug app built with `-O` (optimized, still file by file and testable) was opened with `open`, ran 60 seconds idle, then `top -l 6 -s 10` and `scripts/usage.swift` sampled it over the same 50 seconds, and `footprint` read it once after. `top` reports CPU for each interval after the first sample, so the first is dropped. Its idle wakeups are a running total, checked against `ri_pkg_idle_wkups` from `proc_pid_rusage`. Package idle wakeups count only while the whole chip is idle, so they read 0 on a busy Mac whatever Stow does; interrupt wakeups are the figure to compare. Typing is 50 characters inserted at the end of a note's editor. After each key the test lets queued main-thread work run, runs a run-loop pass, then lays out and draws every open window. One warm-up run is dropped and 3 timed runs are averaged, in the hosted `TypingMeasureTests`, which run only with `STOW_MEASURE=1`. The last case types into a short note with the 30-card, 20-note load hosted, the board and the 5 note windows laid out.
- Two other runs of the same script, made while a backup was running on the Mac, read 2 to 6 times slower for typing and were discarded; the table holds two runs that matched an earlier quiet one.

| | CPU, `top` mean / max | CPU, `proc_pid_rusage` | Interrupt wakeups | Package idle wakeups | Phys footprint (`footprint`) |
| --- | --- | --- | --- | --- | --- |
| Run 1 | 0.04% / 0.20% | 0.0442% (22.1 ms) | 0.08/s | 0.00/s | 39.9 MB |
| Run 2 | 0.04% / 0.20% | 0.0504% (25.2 ms) | 0.08/s | 0.00/s | 40.0 MB |

| Typing 50 characters | 4 KB note | 46 KB note | 100 KB note | Short note, board and 5 note windows open |
| --- | --- | --- | --- | --- |
| Run 1 | 0.142 s | 0.688 s | 1.388 s | 0.375 s |
| Run 2 | 0.140 s | 0.688 s | 1.380 s | 0.354 s |

- The app is idle: about 25 ms of CPU and 0.08 interrupt wakeups per second over 50 seconds. Typing cost grows with the length of the note being edited: about 5 times the 4 KB time at 46 KB, and 10 times at 100 KB. Typing in a short note while the board and note windows are open costs 0.35 to 0.38 s for 50 keys, about 2.5 times the 4 KB note alone: the board and the other note windows do work on every key.

Release 0.3.1 validation on 2026-11-12, macOS 26.5 (Apple silicon), Xcode 26.6, with the card outlines and Merged group, the GitHub request changes, and the split release workflow merged:

- `./scripts/release.sh 0.3.1` ran `./scripts/test.sh`, which passed: 227 XCTest and 70 Swift Testing cases in the package, and 148 hosted cases. New coverage includes the approved and merged outlines, the Merged group, each keep time, one refresh result applied twice, a literal 0.3.0 `state.json`, the purple's contrast in every built-in theme, refusals and rate-limit headers, list page sizes, by-ID fetches only for cards the lists didn't return, and an activation right after a failed refresh. The fixes merged earlier in this release added restyling only the changed lines, link and click-away hit tests, and the `gh` process and state lock checks.
- `./scripts/build.sh Debug` and `./scripts/build.sh Release` both reported BUILD SUCCEEDED.
- The Debug smoke test, labeled 0.3.1 build 5, against a new synthetic folder exited 0 and wrote 14 checks, all true.
- Not run yet: `./scripts/accessibility.sh`, the `acceptance` run on an Intel runner, the release workflow, whose first run is this release, keyboard navigation, VoiceOver, and the manual checks above. The Merged group and the purple outline haven't been checked by hand.

GitHub request measurements on 2026-11-12, macOS 26.5, `gh` 2.103.3, against an account with 57 open authored pull requests, none with more than one review request, and no pins. Each row is one read-only `gh api graphql` query of the authored list with Stow's card fields, sent between another local client's bursts. Only numbers were kept: time, status, `rateLimit { cost nodeCount }`, the `X-RateLimit-*` headers, and `gh api rate_limit` read before and after.

| List query (pull requests × review requests) | Time | `nodeCount` | `X-RateLimit-Used` vs `rate_limit` used |
| --- | --- | --- | --- |
| Before: 100 × 100 | 8.8 s, 7.1 s | 10,100 | 3,117 vs 3,117; 24 vs 2 |
| 100 × 10 | refused twice in 0.3 s; then 502 after 10.9 s | — | 5,000 vs 3,117 on both refusals |
| 50 × 10 | 8.2 s | 550 | 23 vs 1 |
| After: 25 × 10 | 4.8 s, 3.6 s | 275 | 1 vs 1; 29 vs 2 |

- Every query that answered cost 1. Time grows with the number of pull requests, not review requests: 50 or more take 7 to 11 seconds, near the point where GitHub returns an HTML 502 page instead, and 25 take about 4.
- The header didn't follow the query's shape. Responses carried one of two counters with different reset times, and only one matched `rate_limit`. The two refusals were HTTP 200 with a `RATE_LIMIT` error and no data while `rate_limit` showed 1,883 left; the 502 and the refusals didn't move `rate_limit`.
- Requests for a refresh where every card is listed: 5 before (the list, the search, and three by-ID batches for 57 known cards), 4 after (three list pages and the search). With 25 or fewer authored pull requests, 2.
- The measurement sent 8 queries; the 5 that answered cost 5 points.

Release 0.3.0 validation on 2026-11-05, macOS 26.5 (Apple silicon), Xcode 26.6, with live notes, the update check, and the audit fixes merged:

- `./scripts/release.sh 0.3.0` ran `./scripts/test.sh`, which passed: 204 XCTest and 47 Swift Testing cases in the package, and 131 hosted cases. New coverage includes styling a 64 KB line of unclosed marks within 2 seconds (24 seconds before the fix), repository colors at 4.5:1 on 268 surfaces, a new note taking focus once, Settings' level after the last pinned note closes, reviews on other people's cards, release pages tied to their tag, and a stable release keeping pre-releases away.
- `./scripts/build.sh Release` reported BUILD SUCCEEDED, and a Debug build labeled 0.2.0 was made for hands-on checks.
- The Debug smoke test against a new synthetic folder exited 0 and wrote 14 checks, all true. Its board capture replaces the README image.
- PR 23 then added one hosted test: a board note being typed in shrinks while another app is in front and grows again on return. It failed without the fix, and the 17 hosted editor tests passed with it.
- `./scripts/accessibility.sh` passed its three audits, of the board, a detached note, and Settings, on the release with that fix. The first two attempts timed out until Automation Mode was approved.
- The `acceptance` workflow built a universal Debug app and passed its smoke checks on an Intel runner with macOS 15. The owner also tried that build hands-on on an Intel Mac with macOS 26.5.2, which is where the note issue was found.
- Not run: keyboard navigation, VoiceOver, and the manual checks above.

Update check validation on 2026-11-04, macOS 26.5 (Apple silicon), Xcode 26.6:

- `./scripts/test.sh` passed: 182 XCTest and 47 Swift Testing cases in the package, and 121 hosted cases. New coverage includes version ordering, release parsing, the release-page check, the daily rule, the request settings, fetches through a stubbed protocol with the size limit, the setting off by default, daily checks once on, a dismissal across relaunches, and Check for updates… with the setting off.
- `./scripts/build.sh Debug` and `./scripts/build.sh Release` both reported BUILD SUCCEEDED.
- The Debug smoke test against a new synthetic folder exited 0 with all 14 checks true; `singleProfileWritesNoIndex` shows the setting, off by default, wrote nothing.
- The real request and session, sent to a local listener, carried only `Host`, `Accept`, `X-GitHub-Api-Version`, `User-Agent: Stow`, `Accept-Language: en`, `Accept-Encoding`, and `Connection`. One live request to GitHub read releases 0.2.1, 0.2.0, and 0.1.0: nothing newer for 0.2.1, and 0.2.1 offered to 0.2.0.
- In-process renders of the board notice and Settings → Updates, with synthetic state, were inspected.
- Not run: `./scripts/accessibility.sh` and the Updates manual check above.

Notes and board polish validation on 2026-11-04, macOS 26.5 (Apple silicon), Xcode 26.6:

- `./scripts/test.sh` passed: 178 XCTest and 47 Swift Testing cases in the package, and 126 hosted cases. New coverage includes steady short ages, one title rule for the editor, rows, and exports, repository colors that keep 4.5:1 contrast on every preset, check status icons and tones, checks kept on their own line under a state line that never repeats them, pinned cards counting toward Show more, a board note that stays a few lines until edited and shrinks after a click elsewhere, a note menu that appears only with something to offer, Settings sharing the pinned windows' level, several notes open at once, recent commits fetched with the reviews request without an extra call, and saved layouts that still carry the two removed note settings.
- `./scripts/build.sh Debug` and `./scripts/build.sh Release` both reported BUILD SUCCEEDED, and the Debug smoke test wrote 14 checks, all true. Its board capture showed the colored repository names, the check icons, the Notes arrow, and Show more past three demo cards.
- `./scripts/accessibility.sh` first failed one contrast check: the board footer's 9-point muted text. It's now 10 point, like the card text that failed the same way before, and then all three audits passed, of the board with an open note, a detached note, and Settings, including contrast with the new colors.
- Not run: keyboard navigation, VoiceOver, and light-theme contrast through the audit. The owner tried the combined build hands-on through several rounds.

Live notes validation on 2026-11-04, macOS 26.5 (Apple silicon), Xcode 26.6:

- `./scripts/test.sh` passed: 169 XCTest and 47 Swift Testing cases in the package, and 123 hosted cases. New coverage includes Markdown style ranges, live styling that keeps the source, links opening from Command-click or the context menu only, board notes growing to a limit, the board following the cursor as a note grows, note window titles, and the network tripwire run against the editor.
- `./scripts/build.sh Debug` and `./scripts/build.sh Release` both reported BUILD SUCCEEDED.
- The Debug smoke test against a new synthetic folder exited 0 and wrote 14 checks, all true. Its detached-note capture and a hosted capture of an open board note were inspected: the title, heading, emphasis, quote, link, and code styles showed as typed, and the open note showed all of its lines.
- Restyling took about 25 ms per keystroke on a 46 KB synthetic note in a Release build, growing with note size.
- `./scripts/accessibility.sh` passed its three audits, of the board with an open note, a detached note, and Settings, with no issues.
- Not run: keyboard navigation, VoiceOver, and the hands-on note checks.

Release 0.2.0 validation on 2026-11-04, macOS 26.5 (Apple silicon), Xcode 26.6:

- `./scripts/test.sh` passed: 160 XCTest and 47 Swift Testing cases in the package, and 115 hosted cases. New coverage includes code ranges in Markdown, fixed-width code in the editor (with typing undo kept), removing a note's pull request link, saved owners with older logins, a newer profile list, and opening a profile when the folders can't be read.
- `./scripts/build.sh Debug` and `./scripts/build.sh Release` both reported BUILD SUCCEEDED.
- `./scripts/accessibility.sh` passed its three audits, of the board, a detached note, and Settings, with no issues.
- The Debug smoke test against a new synthetic folder exited 0 and wrote 14 checks, all true. Its board and settings captures replace the README images, and were inspected before inclusion.
- `./scripts/package.sh` built a universal (arm64 and x86_64) Release ZIP of 0.2.0, build 2. Its ad-hoc signature, with the hardened runtime, and its SHA256 both verified. The ZIP stayed local.
- On 2026-11-04 GitHub's hosted macOS runners took no jobs for several hours ("not acquired by Runner"). PRs #6 and #7 were merged on the local results above.
- Not run: the profile manual checks above, keyboard navigation, VoiceOver, and an external display. How code looks in notes and the delete confirmation were not checked by hand.

Local validation on macOS 26.5 (Apple silicon), using Xcode 26.6:

- `./scripts/test.sh` passed. Coverage includes saved section state, live font changes preserving source/selection/undo, background-only opacity, independent persisted board/note pinning, the Markdown image-network tripwire, legacy storage migration, live Markdown reloads from in-place and atomic external saves, conflicts and deletion handling, fresh export snapshots, private transfer files, and backup restoration with window reconstruction. It also covers restores that keep this Mac's GitHub settings and turn restored accessories off, `gh` path checks, bounded lazy details, the single-writer lock, the first-launch GitHub opt-in, board layout preferences, collapsible board notes, and deterministic refresh coordination.
- A fresh synthetic Debug launch passed its smoke checks and exited normally after flushing the last edit. They exercise detachment, close-without-deletion, independent window level, board reopening through the application delegate, paste, accessories, notes-only use, and persisted restoration data. Hosted tests reconstruct windows; these are not physical desktop interaction checks.
- On 2026-11-03 a universal Debug build (arm64 and x86_64) passed the 12 smoke checks it had then on this Mac. A second launch against the same synthetic state exited at once, brought the running copy forward, and left `state.json` unchanged.
- On 2026-11-04 the `acceptance` workflow ([run 41762637542](https://github.com/byanthny/stow/actions/runs/41762637542)) built the universal Debug app and passed all 12 smoke checks it had then on a `macos-15-intel` runner: macOS 15.7.9, x86_64. This is automated runtime evidence for Intel, not a hands-on check.
- A Finder-style launch with the ordinary application search path found the installed `gh` and reused its authentication. Three real pull requests matched independent API checks for title, state, draft, mergeability, merge state, review decision, and checks summary. Live state and responses stayed outside Git. Cached restart/offline behavior and pin retention also have synthetic coverage.
- The universal Release build and local ZIP passed architecture, ad-hoc signature, and SHA256 checks. Synthetic board and settings captures were visually inspected before inclusion in the README.

Profiles branch validation on 2026-11-04, macOS 26.5 (Apple silicon), Xcode 26.6, running the profiles work:

- `./scripts/test.sh` passed with 0 failures. The new coverage includes the profile catalog and index, owner selection and grouping, profile sessions, and the hosted owner and profile views.
- `./scripts/build.sh Debug` and `./scripts/build.sh Release` both reported BUILD SUCCEEDED.
- The Debug smoke test (`--stow-testing-state <new empty folder> --stow-demo --stow-smoke-test`) against a new synthetic folder exited 0 and wrote 14 checks, all true. They add `launchHoldsLocks` and `singleProfileWritesNoIndex` to the earlier 12: the run held `.stow-app.lock` and `.stow.lock` and wrote no `profiles.json`.
- `git diff --check` and `git diff --cached --check` were clean.
- After moving headers into the title bar row, starting notes by typing, and adding card icons, `./scripts/test.sh` passed 147 XCTest, 47 Swift Testing, and 111 hosted cases. Hosted tests check that the board and detached note headers fill the title bar row, that a click there reaches the board's **+** button, and that an empty started note goes away. Renders of the synthetic board at 380 and 320 points and of a detached note were inspected; these changes were not yet checked by hand.
- Not run: `./scripts/accessibility.sh`, which needs the owner's approval because it moves the pointer. `./scripts/package.sh` was not run. No profile manual check above was run: several profiles on screen, hide and show, keyboard switching, the Dock and Window menus, VoiceOver, window restoration, deleting to the Trash with Put Back, a second launch handing over, and an older build opening the first profile. Automated tests cover the lock, index, discovery, deletion, and mismatch logic with injected folders, not the on-screen flows. A real-account mismatch was not tested.

One packaged Release launch with two synthetic notes, three cached PR cards, a failing `gh` stub, and a warm filesystem measured 248 ms from process entry to the first-board callback. RSS after five seconds was 105.3 MiB; the CPU snapshot was 0.1%. The app bundle was 9,725,976 bytes and the ZIP 2,820,745 bytes. This is one local sample, not a cold-start benchmark or a long-term idle profile.

The initial native commit also passed the pinned Xcode 16.4 CI run: package and hosted tests, Debug, universal Release, and secret scans. CI checks for later commits are recorded on the PR.

Hands-on acceptance on 2026-11-03, macOS 26.5 on Apple silicon with the built-in display, using the universal Debug build and synthetic state:

- Spaces: the board follows desktop switches. Passed.
- Full-screen apps: Stow windows stay out of other apps' full-screen spaces. That is the intended behavior, so windows no longer request full-screen auxiliary placement.
- Dock and focus: the board reopens from the Dock and Command-0, and a note takes focus again after switching apps. Passed.
- First-launch GitHub prompt: fresh state without demo data shows the card and it behaves as designed. Passed.
- Skipped by the maintainer for now: keyboard navigation, VoiceOver, Reduce transparency and Increase contrast, and minimum widths.

Accessibility audit on 2026-11-03, macOS 26.5 on Apple silicon with Xcode 26.6 and synthetic demo state:

- The first `./scripts/accessibility.sh` run failed all three audits. Stow's findings: each window's SwiftUI hosting group and the board's lazy list had no description. The 9-point muted status, check, and timestamp text on pull request cards failed contrast in the default theme. SwiftUI's `Menu` (note actions, theme preset) and menu-style `Picker` (pull requests before Show more) gave assistive apps no press action.
- Fixes: the hosting views are labelled Board, Note, and Settings, and the board list Board contents. That card text is now 10 point. Both menus are AppKit pull-down buttons, and the picker is segmented. The note, Settings, and refreshed README captures were checked visually.
- Afterwards all three audits passed in 23 seconds of test time. `./scripts/test.sh` passed 144 tests (64 core XCTest, 45 Swift Testing, and 35 hosted cases), and a fresh synthetic smoke run passed its 12 checks.
- Exempt as system UI: the virtual Touch Bar that UI testing adds, and a group inside the macOS 26 titlebar zoom button. A low-battery notification over the board once failed a contrast check, because the audit measures what is on screen. After the Mac slept, Automation Mode needed approval again, and unapproved runs timed out. A separately running copy of Stow kept running through a test run.
- A one-off trial on a GitHub `macos-15` runner with Xcode 16.4 (a 1024-point 1x display, Reduce Transparency on) passed every check except contrast. It flagged 10-point muted text on pull request cards ("Approved", a check state, a review line, a timestamp), the 9-point board footer, and the Reduce Transparency caption. Other text in the same style passed. The muted color's nominal contrast on Stow's backgrounds is 5.5–6.5:1, above the 4.5:1 WCAG minimum for small text. A brighter muted color or larger text would also pass on 1x displays; that is a design decision.

Still pending: monitor changes with an external display, a hands-on pass on Intel hardware (the automated x86_64 smoke run passed), keyboard navigation, VoiceOver and display accessibility settings, and extended idle/typing measurements. macOS 14 runtime behavior is untested: GitHub retired its `macos-14` runners on 2026-11-02, and no macOS 14 machine is available. The current machine and hosted tests do not establish those results.
