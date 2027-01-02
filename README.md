# Stow

A small native macOS board for your notes and GitHub pull requests.

**Beta.** Expect rough edges, and keep backups of notes you care about.

[Download](https://github.com/byanthny/stow/releases) · [Website](https://stow.byanthny.com) · [Guide](docs/guide.md) · [Roadmap](docs/roadmap.md)

<table>
  <tr>
    <td valign="top"><img src="docs/images/board.png" width="360" alt="Stow board with pull requests and notes"></td>
    <td valign="top"><img src="docs/images/panels.png" width="360" alt="Stow board with a colored panel behind each module"></td>
  </tr>
  <tr>
    <td align="center">Pull requests and notes on one board</td>
    <td align="center">With a panel behind each module</td>
  </tr>
</table>

## Features

- **Notes** are plain Markdown files on your Mac. Keep them on the board or pop them out into windows that can stay on top.
- **Secure notes** keep a password or a code in your Keychain, hidden until you click.
- **Pull requests** are sorted into what needs you and what's waiting, with their checks and reviews. Stow only reads from GitHub.
- **Modules** fill the board. Turn GitHub off for a plain notes app, or [build your own](docs/modules.md) from one Swift file.
- **Profiles** keep separate setups, such as work and personal.
- **Themes** set the colors, fonts, and opacity, and [share as short text](docs/appearance.md).

The [guide](docs/guide.md) covers all of it, with shortcuts.

## Install

You need macOS 14 or later.

1. Download the DMG from [Releases](https://github.com/byanthny/stow/releases) and drag Stow to Applications.
2. Open it. Beta builds are unsigned, so macOS asks you to allow Stow the first time.
3. For pull requests, install [GitHub CLI](https://cli.github.com/), run `gh auth login`, and choose **Use GitHub** in Stow.

See [installation](docs/install.md) for tested Macs, checking a download, and moving to another Mac.

## Privacy

Your notes stay on your Mac. There's no Stow account, analytics, or cloud sync. GitHub and update checks are off until you turn them on. See [privacy and recovery](docs/privacy.md).

## Build

With Xcode 16.4 or later, open `Stow.xcodeproj` and run the **Stow** scheme. There are no third-party dependencies. [Contributing](CONTRIBUTING.md) covers the scripts, tests, and sample data.

Coding agents should start with [AGENTS.md](AGENTS.md), then [architecture](docs/architecture.md).

## Help

[Report a bug](https://github.com/byanthny/stow/issues/new?template=bug.yml) or [suggest a feature](https://github.com/byanthny/stow/issues/new?template=feature.yml), without pasting private notes or tokens. Report vulnerabilities privately, as the [security policy](SECURITY.md) describes.

## License

[GNU General Public License v3.0 or later](LICENSE).
