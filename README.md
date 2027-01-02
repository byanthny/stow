# Stow

A small native macOS board for Markdown notes and GitHub pull requests.

**Beta.** Download the unsigned DMG from [Releases](https://github.com/byanthny/stow/releases), or build it yourself. Expect rough edges, keep backups of notes you care about, and [report bugs](#reporting-bugs) with the issue forms.

Keep notes on the board or detach them into separate windows. Each detached note has its own always-on-top setting. Closing a note window keeps the note; deleting it is explicit. The board groups pull requests into “Needs you” and “Waiting” using observed GitHub state, and keeps cached cards when a refresh is incomplete.

Keep separate setups as profiles, such as work and personal. Each has its own notes, pull requests, layout, and theme, and profiles can be hidden, shown, and switched from the keyboard. Filter the board by GitHub organization or user, or group pull requests by organization or repository.

What fills the board comes from [modules](docs/modules.md), and GitHub is one. Each can sit on a panel in its own color, carry an icon, or move to a window of its own, and you can build your own from one Swift file.

GitHub is optional and stays off until you turn it on. Notes work without `gh`, an account, or a network connection. Accessories are optional too: the bundled `org.stow.sample` provider is disabled by default.

Checking for updates is off until you turn it on in Settings → **General**. Stow then asks GitHub once a day whether a newer version is out, and again within the hour after a check fails. The board links to its release page; nothing is downloaded. **Check for updates…** in the Stow menu asks once, any time. The request sends no account or cookies, and GitHub sees your IP address; see [privacy](docs/privacy.md#update-check).

<img src="docs/images/board.png" width="360" alt="Stow board with pull requests and notes"> <img src="docs/images/panels.png" width="280" alt="Stow board with a colored panel behind each module">

## Requirements

- **Running:** macOS 14 or later. Hands-on testing so far covers macOS 26 on Apple silicon and Intel, and automated smoke checks pass on Intel with macOS 15. Stow is untested on macOS 14; see [verification](docs/verification.md).
- **Building:** Xcode 16.4 or later. Xcode 16.4 needs macOS 15.3 or later, so Stow can't be built on macOS 14.
- **Pull requests (optional):** [GitHub CLI](https://cli.github.com/), signed in to `github.com`.

## Appearance

Choose a light or dark preset, adjust colors and background opacity, and set separate interface and note fonts, sizes, and note line height. Changes apply to the board and open notes. Copy, paste, edit, or share a short plaintext theme config. Import and export use `.conf`; existing JSON themes remain readable. See [appearance and themes](docs/appearance.md).

```ini
preset = graphite
font-family = Menlo
font-size = 14
background-opacity = 0.85
```

<img src="docs/images/appearance.png" width="440" alt="Stow settings after a search for Appearance">

## Build

Use Xcode 16.4 or later with its command line tools selected. Open the checked-in project:

```sh
open Stow.xcodeproj
```

Choose the **Stow** scheme and run. Stow has no third-party dependencies. XcodeGen is only needed when changing `project.yml`; project generation is not a setup prerequisite.

From the repository root:

```sh
./scripts/test.sh
./scripts/build.sh Debug
./scripts/package.sh
```

The scripts put their output in `build/`. Pass another directory as the second build argument or the first test/package argument, for example `./scripts/package.sh build/local`. Packaging builds a universal Release app for Apple silicon and Intel, signs it ad hoc for local use, and writes `Stow.zip` and its SHA256 checksum. This is a development package; Developer ID distribution and notarization are not configured.

## Use

For a local package, unzip `Stow.zip` and move `Stow.app` to Applications. See [installation](docs/install.md).

- Create a note with **Command-N**. Its first line is its title. Markdown shows as you type: headings, bold, italic, strikethrough, quotes, lists, links, and code. The marks stay visible, and the file stays plain Markdown.
- Keep code snippets in notes. Inline code and fenced code blocks show in a fixed-width font.
- Open a link in a note with **Command**-click, or **Open Link** in its context menu. An open note on the board shows a few lines, grows to all of its text while you type in it, and shrinks back when you click elsewhere or switch to another app, opening again when you return. Its header buttons pick its color, export it, or delete the note, and **Show Markdown file** is in its ⋯ menu.
- Paste a canonical `https://github.com/example/project/pull/42` URL outside the editor to pin a pull request. Text following one URL becomes an attached note; after any other web address, it becomes a note linked to that page. Other or ambiguous text stays intact as a note.
- Use the header pin to keep the board on top or let it sit behind other windows. Detached notes keep their own pin settings.
- Settings is one page with a search field at the top: press **Command-F** and type a word, such as "font" or "login", to see only the settings that match.
- Settings → **General** has three settings, each off until you turn it on, for every profile on this Mac: **Open at login**; **Show in menu bar**, an item with **New note**, **Show board**, and the active profile's five most recent notes; and a **Quick note shortcut** you record, which opens a new note in its own window from any app. The shortcut uses macOS's hot key API, which sees only that shortcut and needs no Accessibility permission. A backup never carries these settings.
- Detach a note into its own window with the arrow button in its header. Use **Command-0** or the Dock icon to reopen the board.
- Task-list lines such as `- [ ] Milk` show as boxes you can click; turn off **Checklists in notes** in Settings → **Notes** to see them as plain text. Type `[]` at the start of a line, with or without a `-` before it, for a new box: Stow writes `- [ ] ` with its space. Return on a list item starts the next one, with a new box, the same bullet, or the next number, and Return on an empty item right under another item ends the list. **Edit → Checklist** (**Shift-Command-L**) makes the selected lines into items or back, and **Mark as checked** (**Shift-Command-U**) ticks them. A folded note shows how many items are done, like "2 of 5". The file stays plain Markdown that GitHub and other editors read.
- Give a note a color with the palette button in its header, which shows a row of colors. The color mixes into the theme, only as far as the text stays readable, on the board and in the note's own window. The slashed circle, **None**, goes back to the theme's note color.
- Turn on **Secure notes** in Settings → **Notes** to keep a note's own text hidden, such as a password or a code. Make one with the lock beside **Start typing a note…** or **File → New secure note…** (**Shift-Command-N**), or choose **Make secure…** in a note's ⋯ menu; **Make plain note…** turns it back. The board shows a lock and the title you give it. The text is kept in your login Keychain instead of the note's file, backups, or exports, and shows only when you click it. **Copy** clears the clipboard after a minute unless you copied something else. A secure note can delete itself after an hour, a day, or a week. See [privacy](docs/privacy.md#secure-notes).
- Turn on **Hide note previews** in Settings → **Notes** to blur folded notes until the pointer rests on one and keep note text out of window titles and the menu bar.
- The board shows **Needs you**, **Notes**, **Waiting**, **Watching**, then **Merged**. Section titles stay visible while you scroll, and each pull request section shows three cards before **Show more**. Pinned cards come first and count toward the three, but always show. Click a section's title to collapse it; Stow remembers the choice. Each card shows its repository's name in that repository's own color, and a GitHub-style icon for its checks: a green check when they passed, a red cross when they failed, and an amber dot while they run. An approved pull request has a green outline, which goes once commits land after the approval, and a merged one a purple outline. Pin someone else's pull request to keep it in **Watching**. Merged and closed pull requests move to **Merged**, folded until you open it, and leave after a day; choose an hour, a week, or not keeping them in Settings → **Modules**. Pinned ones stay in Waiting until you unpin them. Watching and Merged hide while empty. Notes show as one-line rows: click one to open it to a few lines, keep as many open as you like, and the one you type in opens fully. The pop-out button gives a note its own window. A note about a pull request sits right under its card, a card with notes always shows, and the section's header counts those notes; once the card leaves the board, its notes move to Notes, which counts only the notes it lists. A note's ⋯ menu has **Add link…** for any web page and **Copy with link**, which copies the note's text with the address after it. Drag a folded note to put Notes in your own order, or use **Move Up**, **Move Down**, and **Move to Top** in its ⋯ menu; new notes start at the top. Each card says when its pull request was last active, like "Active 2h ago", and a small clock marks a card Stow couldn't refresh. Expanding a card shows its checks, reviews, latest comment, and last three commits, fetched in the same request as its reviews. Change the order, the card count, and whether the header shows the title in Settings → **Board**, and whether notes start folded in Settings → **Notes**. **Group pull requests by** in Settings → **Modules** puts each section's cards under a heading for their repository or organization.
- On first launch, Stow asks before using GitHub; change it later in Settings → **Modules**. Install [GitHub CLI](https://cli.github.com/) and authenticate outside Stow with `gh auth login --hostname github.com`. Stow uses that existing login; it does not extract or save a token. Use **Choose gh…** if automatic discovery fails.
- A speech bubble on a card counts its unresolved review conversations, and a dot marks comments from others since you last expanded the card or opened it on GitHub.
- Turn on Settings → **Modules** → **Keep pull requests you’ve reviewed** to keep open pull requests you reviewed on the board, marked Watching. A card says “Updated since your review” when it has a commit after your latest review. Each refresh then sends one more GitHub search.
- Click a pull request to load details. Stow reads GitHub state; it does not merge, review, or modify pull requests.

## Notes and Backups

Stow keeps its data in `~/Library/Application Support/Stow/`. That folder holds the first profile, and other profiles live in `profiles/<UUID>/` inside it. See [privacy and recovery](docs/privacy.md#local-data) for what each file holds.

Notes are live UTF-8 Markdown files in each profile's managed folder. Use **Open notes folder** in Settings or **Show Markdown file** on a note to edit them in another app. Stow reloads external changes and preserves both versions when it detects conflicting edits. Keep managed UUID filenames unchanged.

Import or export ordinary `.md` copies, or use **Save backup…** for a profile's notes and full setup. Backups are per profile: each holds one profile and never the profile list, and restoring one replaces only that profile. Restore validates the backup and keeps the previous files before replacing the setup. Full backups contain private note and cached PR data; theme configs share appearance separately. See [notes, configs, and backups](docs/portability.md).

## Reporting Bugs

Open an issue with the [bug report form](https://github.com/byanthny/stow/issues/new?template=bug.yml). It asks for the Stow version or commit, your macOS version and Mac, whether GitHub is on, and steps to reproduce. Use synthetic data: never paste private notes, pull request data, or tokens. Suggest a change with the [feature request form](https://github.com/byanthny/stow/issues/new?template=feature.yml).

Report vulnerabilities privately as described in the [security policy](SECURITY.md), not in an issue.

## Development

The Swift package tests the core, GitHub transport, and accessory contract independently of the app. `scripts/test.sh` also runs the hosted app tests using local ad-hoc signing and an isolated test host. `scripts/accessibility.sh` runs Xcode's accessibility audit against the Debug app through UI automation. The app uses AppKit windows, SwiftUI views, and a native text editor.

Read [architecture](docs/architecture.md), [appearance](docs/appearance.md), [modules](docs/modules.md), [accessories](docs/providers.md), [privacy and recovery](docs/privacy.md), and the [verification checklist](docs/verification.md). Feature acceptance, macOS 14 behavior, and performance claims require recorded validation; see that checklist for current evidence.

See the [roadmap](docs/roadmap.md) for the ordered release, public-site, and extension queue.

## Contributing

See [contributing](CONTRIBUTING.md).

## License

Stow is free software under the [GNU General Public License v3.0 or later](LICENSE).
