# Installation

## Requirements

- **Running:** macOS 14 or later, on Apple silicon or Intel. Stow hasn't been tested on macOS 14.
- **Building:** Xcode 16.4 or later. Xcode 16.4 needs macOS 15.3 or later, so Stow can't be built on macOS 14.
- **Pull requests (optional):** [GitHub CLI](https://cli.github.com/), signed in to `github.com`.

## Install

Download `Stow-<version>.dmg` from [Releases](https://github.com/byanthny/stow/releases), open it, and drag Stow to Applications. If you open Stow from the disk image or from Downloads instead, it offers to move itself to Applications, and from the disk image it can also eject the disk image and move it to the Trash if you tick that box. From 1.0 on, the app and its DMG are signed with a Developer ID and notarized by Apple.

Versions before 1.0 are unsigned, so macOS blocks them the first time. To open one, try to open it once, then go to **System Settings → Privacy & Security**, scroll to **Security**, click **Open Anyway**, and enter your password. The button stays for about an hour.

GitHub Actions builds each DMG from its release tag. To check a download, put its `.sha256` file beside it and run the first command in that folder, or run the second with GitHub CLI:

```sh
shasum -a 256 -c Stow-<version>.dmg.sha256
gh attestation verify Stow-<version>.dmg --repo byanthny/stow
```

To build it yourself, run `./scripts/package.sh`, unzip `build/Stow.zip`, and move `Stow.app` to Applications. That package is signed ad hoc for your own Mac. Only use DMGs from this repository's Releases, and don't share ad-hoc builds or open ones from anywhere else.

## First launch

Stow appears in the Dock. Command-N creates a note; Command-0 reopens the board. Closing the board leaves detached notes open. Closing a detached note returns it to the board. Delete is a separate note action that also removes the managed Markdown file.

GitHub is optional and off until you choose it. Install and authenticate GitHub CLI separately with `gh auth login --hostname github.com`, then choose **Use GitHub** on the board's first-launch prompt or enable pull requests in Settings. Choose the installed `gh` executable there if discovery fails. Disabling GitHub leaves notes usable.

Stow starts with one profile. To keep separate setups, such as work and personal, choose **New profile…** from the File menu, the Dock menu, the board's profile menu, or Settings → **Profiles**. Each profile has its own notes, pull requests, layout, and theme, and a new one starts with GitHub off. See [privacy and recovery](privacy.md#profiles) for where profiles are kept.

[Using Stow](guide.md) covers the board, notes, pull requests, and shortcuts.

## Update

1. Quit Stow.
2. Download the new DMG, open it, and drag Stow to Applications. Choose **Replace**.
3. Open Stow. Your notes and settings are where you left them. If macOS asks for Keychain access to a secure note, choose **Always Allow**.

Settings → General → **Check for updates** tells you when a new version is out. To go back to 0.9, see [notes, configs, and backups](portability.md#go-back-to-09).

## Uninstall

1. To keep your notes, open each profile. Choose **Make plain note…** for every secure note whose text you want, because backups and exports leave that text out. It keeps only the hidden text, so add the title if you need it. Then save a backup or export the notes, outside Stow's folder.
2. In each profile, delete the secure notes that are left, which removes their text from your Keychain. If Stow is already gone, delete the "Stow secure note" items in Keychain Access.
3. Turn off Settings → General → **Open at login**, then quit Stow.
4. Move Stow from Applications to the Trash, and with it `~/Library/Application Support/Stow/`, which holds every profile's notes, and `~/Library/Preferences/com.byanthny.stow.plist`.

## Move or back up a setup

Backups are per profile. In a profile's Settings, use **Save backup…** to create a private `.stowbackup` containing that profile's notes and full setup, and repeat for each profile you want to move. On the destination Mac, use **Restore backup…** in the profile it should replace, inspect the preview, and confirm replacement. Restoring replaces only that profile, and Stow keeps a pre-restore backup. GitHub CLI authentication and Stow's GitHub settings stay with each Mac.

For a manual copy, quit Stow and back up the entire `~/Library/Application Support/Stow/` folder. It holds every profile: the first profile's files, and the others in `profiles/<UUID>/`. Keep the index, its referenced notes folder, and retained backups together. Copying `state.json` alone does not preserve notes. Keep backups outside the repository and treat them as private plaintext.

Use **Open notes folder** or a note's **Show Markdown file** action to find current live Markdown files; restored setups may use a different versioned folder. Reopen files in external editors after restore. For independent portable copies, export notes as `.md` and appearance as `.conf`. See [notes, configs, and backups](portability.md) and [privacy and recovery](privacy.md).

For source changes, pull the repository, open `Stow.xcodeproj`, and run the Stow scheme. Read [appearance](appearance.md), [modules](modules.md), and [verification](verification.md) for customization and checks.
