# Using Stow

To install Stow, see [installation](install.md).

## Shortcuts

| keys | action |
| --- | --- |
| ⌘N | New note |
| ⇧⌘N | New secure note, when secure notes are on |
| ⌘R | Refresh the board |
| ⌘0 | Show the board |
| ⌘, | Settings |
| ⌘F | Search, in Settings |
| ⌥⌘↓ and ⌥⌘↑ | Open the next or previous note |
| ⌃Tab | Leave a note's text, as Tab types a tab there |
| ⇧⌘L | Turn the selected lines into a checklist, or back, when checklists are on |
| ⇧⌘U | Mark as checked, when checklists are on |
| ⌃⌥1 to ⌃⌥9 | Switch to that profile, once you have two |
| ⌃⌥] and ⌃⌥[ | Next and previous profile, once you have two |

With VoiceOver on, ⌃⌥ is VoiceOver's own key, so switch profiles from the **Profiles** menu.

## The board

The board shows **Needs you**, **Notes**, **Waiting**, **Watching**, then **Merged**. Watching and Merged hide while empty.

- Click a section's title to collapse it. Stow remembers the choice, and titles stay visible while you scroll.
- Each pull request section shows three cards before **Show more**. Pinned cards come first and count toward the three, but always show.
- Change the order, the card count, and whether the header shows the title in Settings → **Board**.
- The pin in the header keeps the board on top, or lets it sit behind other windows.
- Close the board any time. ⌘0 or the Dock icon brings it back.

Cards come from [modules](modules.md), and GitHub is one. Each module can sit on a panel in its own color, carry an icon, or move to a window of its own. [Accessories](providers.md) add a small value to the board or a note. They're optional, and the bundled sample starts off.

## Notes

- Press ⌘N for a new note. Its first line is its title.
- Markdown shows as you type: headings, bold, italic, strikethrough, quotes, lists, links, and code. The marks stay visible, and the file stays plain Markdown. Inline code and fenced code blocks show in a fixed-width font.
- Open a link with a ⌘-click, with **Open link** in its context menu, or with **Edit → Open link** when the cursor is in it.
- Notes show as one-line rows. Click one to open it to a few lines, and keep as many open as you like. The one you type in grows to all of its text. It shrinks back when you click elsewhere or switch to another app, and opens again when you return. **Notes start collapsed** in Settings → **Notes** sets how they start.
- An open note's header has its color, export, delete, and **Detach note**, which gives it a window of its own. **Show Markdown file** is in its ⋯ menu. The **Note** menu in the menu bar has the same actions for the open note, and steps through the notes in the Notes section.
- Each detached note has its own pin to stay on top. Closing its window keeps the note. Only deleting it removes it.
- Drag a folded note to put Notes in your own order, or use **Move Up**, **Move Down**, and **Move to Top** in its ⋯ menu. New notes start at the top.
- Pick a color with the palette button. It mixes into the theme only as far as the text stays readable, on the board and in the note's own window. The slashed circle, **None**, goes back to the theme's note color.
- Turn on **Hide note previews** in Settings → **Notes** to blur folded notes until the pointer rests on one. It also keeps note text out of window titles and the menu bar.

Notes are live files that you can edit in other apps. See [notes, configs, and backups](portability.md).

### Checklists

- Task-list lines such as `- [ ] Milk` show as boxes you can click. Turn off **Checklists in notes** in Settings → **Notes** to see them as plain text.
- Type `[]` at the start of a line, with or without a `-` before it, for a new box. Stow writes `- [ ] ` with its space.
- Return on a list item starts the next one, with a new box, the same bullet, or the next number. Return on an empty item right under another item ends the list.
- **Edit → Checklist** makes the selected lines into items or back, and **Mark as checked** ticks them.
- A folded note shows how many items are done, like "2 of 5".

The file stays plain Markdown that GitHub and other editors read.

### Links

- Paste a pull request's address, such as `https://github.com/example/project/pull/42`, outside the editor to pin it to the board. Text after the address becomes a note attached to it. With GitHub off, an address alone shows as a note.
- Text after any other web address becomes a note linked to that page. Anything else you paste stays as it is, as a note.
- **Add link…** in a note's ⋯ menu links it to any web page. **Copy with link** copies the note's text with the address after it.
- A note about a pull request sits right under its card. The section's header counts those notes, and a card with notes always shows. Once the card leaves the board, its notes move to Notes, which counts only the notes it lists.

### Secure notes

A secure note hides its text, such as a password or a code. Turn on **Secure notes** in Settings → **Notes** first.

- Make one with the lock beside **Start typing a note…**, with **File → New secure note…**, or with **Make secure…** in a note's ⋯ menu. **Make plain note…** turns it back, without the title.
- The board shows a lock and the title you give it. The text is kept in your login Keychain instead of the note's file, backups, or exports, and shows only when you click it.
- **Copy** clears the clipboard after a minute, unless you copied something else.
- It can delete itself after an hour, a day, or a week.

See [privacy](privacy.md#secure-notes) for what is stored where.

## Pull requests

On first launch, Stow asks before using GitHub. Change it later in Settings → **Modules**. Notes work without GitHub, an account, or a network connection. Install [GitHub CLI](https://cli.github.com/) and sign in outside Stow with `gh auth login --hostname github.com`. Stow uses that login and never extracts or saves a token. If it can't find `gh`, **Choose gh…** lets you pick it.

Stow reads GitHub. It doesn't merge, review, or change pull requests.

### What a card shows

- Its repository's name, in that repository's own color.
- Its checks: a green check when they passed, a red cross when they failed, and an amber dot while they run.
- A green outline once it's approved, which goes when commits land after the approval, and a purple one once it's merged.
- When it was last active, like "Active 2h ago". A small clock marks a card Stow couldn't refresh.
- A speech bubble with the number of unresolved review conversations. A dot marks comments from others since you last expanded the card or opened it on GitHub.

Click a card to load its checks, reviews, latest comment, and last three commits, all in one request. Point at it for its buttons: pin it, add a note, or dismiss it. A dismissed card stays off the board until you restore it in Settings → **Modules**, under **Dismissed pull requests**.

### Where cards go

- **Needs you** and **Waiting** come from what GitHub reports. Stow keeps the last cards when a refresh is incomplete.
- Pin someone else's pull request to keep it in **Watching**.
- Merged and closed pull requests move to **Merged**, folded until you open it, and leave after a day. Choose an hour, a week, or not keeping them in Settings → **Modules**. Pinned ones stay in Waiting until you unpin them.
- Turn on **Keep pull requests you’ve reviewed** in Settings → **Modules** to keep open pull requests you reviewed, marked Watching. A card says “Updated since your review” when it has a commit after your latest review. Each refresh then sends one more GitHub search.
- The filter icon in the board's header shows only some organizations or users. It appears once your cards come from more than one.
- **Group pull requests by** in Settings → **Modules** puts each section's cards under a heading for their repository or organization.

## Profiles

A profile is a separate setup, such as work or personal, with its own notes, pull requests, layout, and theme. Make one with **New profile…** in the File menu. Profiles can be hidden, shown, and switched from the keyboard. **Close profile** in the board's profile menu stops one until you open it again, and **Delete…** in Settings → **Profiles** moves its folder to the Trash. See [installation](install.md) and [privacy](privacy.md#profiles).

## Settings

Settings is one page with a search box at the top. Type a word, such as "font" or "login", to see only the settings that match.

Settings → **General** has four settings for every profile on this Mac. Each is off until you turn it on, and a backup never carries them. [Settings as text](portability.md#settings-as-text) can carry the menu bar item and the shortcut.

- **Open at login**.
- **Show in menu bar** adds an item with **New note**, **Show board**, and the active profile's five most recent notes.
- **Quick note shortcut** is one you record. It opens a new note in its own window from any app. ⌘ needs another modifier beside it, so the shortcut can't take over one that apps use, such as ⌘C. It uses macOS's hot key API, which sees only that shortcut and needs no Accessibility permission.
- **Check for updates** asks GitHub once a day whether a newer version is out, and again within the hour after a check fails. The board then links to the release page, and nothing is downloaded. **Check for updates…** in the Stow menu asks once, any time. See [privacy](privacy.md#update-check).

For themes, fonts, and opacity, see [appearance](appearance.md). For Markdown files and backups, see [notes, configs, and backups](portability.md).
