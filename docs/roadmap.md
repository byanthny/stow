# Roadmap

Work through this queue in order. These are future tasks, not authorization to publish, purchase a domain, enroll in paid services, or distribute a release.

## Next

- [x] Settings on one page with a search box, grouped into General, Profiles, Appearance, Board, Notes, Modules, and Backup. Saved choices carry over (0.9.0, 2027-01-01).
- [x] Every card comes from a module that can be turned off, and GitHub is one. A module is one Swift file and one line, built into your own copy, with a [guide](modules.md) and a page on the site (0.9.0, 2027-01-01).
- [x] Tell modules apart on the board: a window of its own for any module, and two switches, off by default, for a panel behind each module, in colors you can pick, and an icon beside each section's name (0.9.0, 2027-01-01).
- [x] Secure notes: Show displays all of the text, deleting a secure note's empty file no longer deletes its text, and a second Copy keeps its full minute on the clipboard (0.9.0, 2027-01-01).
- [x] Releases are beta from here until 1.0. They stay GitHub pre-releases (0.9.0, 2027-01-01).
- [x] Group pull requests by repository in each section, as the board already can by organization: Settings → Board → Group by repository, off by default (0.8.0, 2026-12-29).
- [x] Secure notes, off until turned on in Settings: a title on the board, the note's own text in the login Keychain and hidden until clicked, Copy that clears the clipboard after a minute, and an optional expiry. Make one from the lock beside the Notes composer, or turn a note secure and back from its ⋯ menu. The hidden text never reaches the note's file, the state file, a backup, or an export (0.8.0, 2026-12-29).
- [x] Hide note previews, off by default: folded notes blur on the board until the pointer rests on one, and note text stays out of window titles and the menu bar (0.8.0, 2026-12-29).
- [x] Animate a board note growing and folding back, notes coming and going, the composer, and the update notice, respecting Reduce Motion (0.8.0, 2026-12-29).
- [x] VoiceOver reads section titles as headings and a popped-out note's row by its title, progress indicators have names, and a card's expand arrow has a full click area (0.8.0, 2026-12-29).
- [x] Give a note one of six colors from the palette button in its header. The color mixes into the theme only as far as the text stays readable, on the board and in the note's own window (0.7.0, 2026-12-14).
- [x] Checklists in notes, on until you turn them off: task-list lines show as boxes to click, `[]` at a line start becomes `- [ ] `, Return continues task lists, bullets, and numbered lists, **Edit → Checklist** and **Mark as checked** work from the keyboard, and a folded note shows how many items are done (0.7.0, 2026-12-14).
- [x] Settings → Desktop, each off by default: open at login, a menu bar item with New note, Show board, and recent notes, and a quick-note shortcut that opens a note in its own window from any app (0.7.0, 2026-12-14).
- [x] Notes about a pull request sit under its card, move to Notes when the card leaves, and are counted in the section header (0.6.0, 2026-12-14).
- [x] Notes link to any web page through Add link… or a pasted address followed by text, and Copy with link copies the text with the address (0.6.0, 2026-12-14).
- [x] Notes keep the order you put them in: drag a folded note, or use Move Up, Move Down, and Move to Top (0.6.0, 2026-12-14).
- [x] A Watching section for pinned pull requests from others, and Merged becomes a saved section you can move (0.6.0, 2026-12-14).
- [x] Keep pull requests you've reviewed, off by default, with "Updated since your review" on cards with newer commits (0.6.0, 2026-12-14).
- [x] A green Approved outline in repositories without required reviews, counting only approvals of the head commit (0.6.0, 2026-12-14).
- [x] Show review comments on cards: unresolved conversations and new comments, from the data the refresh already fetches (0.5.0, 2026-12-03).
- [x] Smooth expanding and collapsing that respects Reduce Motion (0.5.0, 2026-12-03).
- [x] Offer to move Stow to Applications, then eject the DMG and move the downloaded DMG to the Trash when asked (0.5.0, 2026-12-03).
- [x] Code-review follow-ups from 0.4.0: a note view keeps its model if its note is removed while it's on screen, the minute clock relies on balanced appear and disappear calls, and the age cache formats under its lock (0.5.0, 2026-12-03).
- [x] Check the board profile menu, keyboard navigation, and VoiceOver by hand (0.5.0, 2026-12-03).
- [x] Say organization instead of owner in the board filter and Settings, with a hint that it's the GitHub organization or user each repository belongs to (0.4.0, 2026-12-02).
- [x] Use as little CPU, memory, and energy as possible: each note is its own observed model, so typing redraws only that note, note heights are measured again only after a change, Stow's own note writes start no merge, and ages share one minute clock. Typing with the board open is about 4 times faster; idle use was already near zero and stays there (0.4.0, 2026-11-15).
- [x] Ask GitHub for less: list pages of 25 pull requests with 10 review requests each, by-ID fetches only for cards the lists didn't return, and a pause only when GitHub refuses a request (0.3.1, 2026-11-12). The review-request search also asks for 25 a page (0.4.1, 2026-12-02).

## 1. Finish native acceptance

- [x] Automated and synthetic workflow coverage is in place for final-edit persistence, detached notes, independent window levels, board reopening, appearance, theme import/export, and section restoration.
- [x] Check real Spaces, full-screen apps, and Dock/focus on macOS 26.5 (2026-11-03). Stow windows stay out of other apps' full-screen spaces by design.
- [ ] Check physical displays, keyboard navigation, and accessibility. Intel passes the acceptance smoke checks in CI on macOS 15, and 0.3.0 was tried hands-on on an Intel Mac with macOS 26.5.2 Tahoe (2026-11-05). macOS 14 is untested because no runner or machine is available; keep unavailable checks explicit.
- [x] Keep notes as live Markdown files with conflict preservation, independent Markdown import/export, and validated full backup/restore. Managed folder selection and cloud sync remain separate future work.
- [x] Record current test, build, packaging, and synthetic workflow evidence in `verification.md`.
- [ ] Finish hands-on acceptance and resolve any data-loss or window-lifecycle problems before release automation.

## 2. Plan profiles and organization views

- [x] Design profiles and repository-owner grouping and sorting: the [profile design](profiles.md) and its [implementation plan](profiles-plan.md), approved 2026-11-03.
- [x] Cover multiple profiles on one Mac, enforce one writer per profile, and keep another Mac independent by default. Implemented on the profiles branch, pending hands-on acceptance.
- [x] Group and sort pull requests by repository owner, and filter by owner per profile.
- [ ] Resolve safe per-profile GitHub account context before claiming simultaneous work/personal account support. Today every profile uses the account `gh` is signed in as, and a different account pauses the profile. Do not switch the user's global CLI account or copy credentials.
- [ ] Review safe setup transfer separately from private note/cache migration or any future sync. Keep this increment local and optional.

## 3. Prepare for public development

- [x] Choose the project license and retain dependency notices before making the repository public: GPL-3.0-or-later, chosen 2026-11-03.
- [x] Review tracked files and history for private data, credentials, machine paths, fixtures, screenshots, and dependency provenance. Keep demos synthetic. Audited 2026-11-03; no history rewrite needed.
- [x] Add concise contribution and security-reporting guidance and supported-platform expectations.
- [x] Add a small release checklist: [maintaining](maintaining.md#releases) and `scripts/release.sh` (2026-11-04).
- [x] Before making the repository public, apply the reviewed settings: private vulnerability reporting, secret scanning with push protection, Dependabot alerts, a `main` ruleset, GitHub-owned actions only, and approval for outside contributors' workflows. Applied, and confirmed on 2026-11-05 against [maintaining](maintaining.md).

## 4. Establish versioned releases

- [x] Choose one lightweight release tool: `scripts/release.sh` suggests the next version from conventional commits and prepares a release pull request against `main`. Release notes are written for each release in `docs/releases`; there is no changelog file.
- [x] Keep the app version, build number, tag, and release notes consistent. [Maintaining](maintaining.md#releases) defines how `feat`, `fix`, and breaking changes bump the version while Stow is 0.x.
- [x] Run release packaging only for an approved version tag. The `release` workflow builds the DMG from a published release's tag in a job that can only read the repository, then checks, attests, and uploads it from a second job that runs no repository code. It hasn't run on a release yet.
- [x] Publish a universal build with a checksum and short installation notes: the DMG in section 5. `./scripts/package.sh` still makes a local ZIP for development.

## 5. Make installation deliberate

- [x] Ship an unsigned alpha DMG with a drag-to-Applications layout, built by GitHub Actions from each release tag with its SHA-256 and a build provenance attestation (owner's call, 2026-11-04). Keep the ZIP for local packages. Use a PKG installer only if a concrete requirement needs installer behavior or privileged setup.
- [ ] Replace the unsigned DMG with Developer ID signed and notarized builds. Confirm enrollment requirements and actual cost first.
- [ ] Protect signing credentials and notarization access in a maintainer-approved release environment. Import them only in trusted release jobs, remove temporary keychains, verify signatures, submit for notarization, and staple and validate the resulting distributable.
- [ ] Exercise download, installation, launch, upgrade, and rollback on a separate Mac or clean test account. Describe the observed Gatekeeper behavior accurately.

## 6. Add a small public home

- [x] Check the app name and the domain. Stow keeps its name and lives at stow.byanthny.com, so no new domain was registered (2026-11-04).
- [x] Build a small static page with synthetic screenshots, requirements, download links, documentation, and the source link: https://stow.byanthny.com, live since 2026-11-04, with no backend, analytics, or third-party requests.
- [x] Point downloads at versioned repository releases instead of duplicating large binaries on the site.

## Resource defaults

- [x] Keep user data and GitHub access local. Use the user's existing `gh` login; provide no Stow server, hosted token store, or credential proxy. Never extract a token.
- [x] Disable unnecessary work: no GitHub polling when integration is off, no disabled-provider execution, and no new hosted scheduler or always-on service.
- [x] Restrict macOS CI to relevant code, project, dependency, and workflow changes; skip docs-only runs where safe. Cancel superseded runs and avoid duplicate builds. Keep cheap secret scanning separate.
- [x] Keep fork PR checks free of signing secrets and release credentials. Never run release or publishing jobs for fork PRs or untrusted PR code, including through `pull_request_target`.
- [x] Do not upload large app packages or raw logs on PRs. Store distributables for approved releases, use short retention for necessary temporary artifacts, and avoid caching private state.
- [ ] Review actual CI minutes, artifact storage, hosting, domain renewals, and developer-program costs before enabling recurring spend. Current account allowances and billing have not been established. Set explicit limits before adding paid services.

## After profiles, in order

Ideas taken from Zed, Ghostty, and Zen, queued until profiles land because they touch the theme, menus, and board code that profiles restructure. Each is opt-in or a setting with a default.

- [ ] Light and dark themes that follow macOS, with a live theme preview. For example, `preset = dark:graphite,light:paper` in the config, as Ghostty does. Arrowing through themes previews them, and Escape restores the previous one, as in Zed.
- [x] A quick-note shortcut that works from any app, like Ghostty's quick terminal. Off by default. Use the standard global hot-key API, which needs no Accessibility permission, never a monitor of every key press (0.7.0, 2026-12-14).
- [ ] Compact mode that hides the board header until the pointer reaches it, as in Zen.
- [ ] A command palette listing every action, as in Zed.
- [ ] One text config for all settings with the defaults shown, as in Ghostty and Zed. It never contains notes, pull requests, account data, or machine paths, so it stays safe to share.

## Later ideas

- [ ] Improve the bundled optional-module experience and document source-based provider reuse before designing installable plugins.
- [ ] Define installable-module packaging, discovery, API compatibility, signing, updates, permissions, and failure isolation before accepting third-party binaries. Keep trusted in-process code clearly identified. Prefer a sandbox that grants each extension only declared capabilities, like Zed's WebAssembly extensions, over loading outside code into the app.
- [ ] Consider a weather accessory or other small providers only after the host contract and installation story are settled. Keep each optional, quiet when disabled, and independent of notes and GitHub.
- [ ] Revisit menu bar UI, widgets, notifications, and GitHub write actions after the core workflow is stable and a concrete need justifies them.
- [ ] Evaluate automatic updates separately from release packaging, including trust, rollback, and ongoing hosting cost. 0.3.0 adds an opt-in update check that only links to the release page.
