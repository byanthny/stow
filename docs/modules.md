# Modules

A module fills sections of the board with cards. GitHub is one. Turn off the modules you don't want: with every one off, Stow is a notes app.

## Use a module

Every module is listed under Settings → **Modules** with a switch and its own settings. All of them start off.

- **GitHub** shows your pull requests. It needs [GitHub CLI](https://cli.github.com/) and asks before it uses your login.
- **Sample cards** shows made-up cards in a section of their own. It uses no network, so it's a safe way to see what a module does.

A module that's off does nothing and shows nothing. It keeps its settings for when you turn it on again. Each profile has its own switches, and new profiles and restored backups start with every module off, except that a restore keeps this Mac's GitHub switch.

**Refresh board** (⌘R) refreshes every module that's on. When a refresh fails, the last cards stay, marked with a clock, and the bottom of the board says what went wrong.

### Tell modules apart

- **Panels behind modules**, at the top of Settings → **Modules**, puts each module's sections on a background of its own, with its cards and their notes to match. The colors start out faint, mixed from your theme so that text stays readable. Pick a panel and a card color for each module under the switch, or click **Reset** to go back. They're part of your theme, so [configs](appearance.md#settings) and exports carry them.
- **Module icons**, in the same place, puts a small icon beside each section's name.
- **A window of its own**: point at a section's name and click the arrow at its end, or right-click the name. All of that module's sections move to one window, and a one-line summary stays on the board. Click the line to bring the window forward. Close the window, or right-click the line, to put the module back.

Both switches start off. A module's window remembers its place, and it comes back the next time Stow opens.

<img src="images/panels.png" width="380" alt="Stow board with a colored panel behind each module">

## Build your own

A module is one Swift file, compiled into your own copy of Stow. There's no way yet to install one that someone else built. To share a module today, share its file.

You need Xcode 16.4 or later and a clone of this repository. The example reads a weather station on your network, one that runs [ESPHome](https://esphome.io/web-api) with its web server on.

### 1. Add the file

Save this as `Sources/StowSampleExtension/WeatherStationModule.swift`. Change the address, the sensor names, and `org.example` to your own.

```swift
import Foundation
import StowExtensionSDK

/// Readings from a weather station that runs ESPHome with its web server on.
public struct WeatherStationModule: StowModule {
    static let id = "org.example.weather-station"
    static let station = URL(string: "http://weather-station.local")!
    static let sensors = ["Outside Temperature", "Outside Humidity", "Wind Speed"]

    struct Reading: Codable {
        var sensor: String
        var text: String
        var value: Double
        var readAt: Date
    }

    public init() {}

    public let descriptor = AccessoryDescriptor.module(id: id, name: "Weather station")
    public let manifest = ModuleManifest(
        enableTitle: "Show weather station", summary: "The latest readings from the station outside.",
        symbol: "cloud.sun", refresh: RefreshPolicy(intervalSeconds: 300, timeoutSeconds: 10),
        sections: [ModuleSectionSpec(id: id, title: "Weather", emptyText: "No readings yet.")],
        settings: [
            ModuleSettingSpec(id: "coldBelow", title: "Warn below (°C)", kind: .number(range: -20...20, default: 3))
        ])

    /// Asks the station for each sensor. An error leaves the last readings on the board, marked as old.
    public func refresh(_ request: ModuleRequest) async throws -> ModuleRefreshResult {
        struct Answer: Decodable {
            var state: String
            var value: Double
        }
        var readings: [Reading] = []
        for sensor in Self.sensors {
            let url = Self.station.appending(path: "sensor/\(sensor)")
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                let answer = try? JSONDecoder().decode(Answer.self, from: data)
            else { throw ModuleError.failed("The station didn't answer for \(sensor).") }
            readings.append(Reading(sensor: sensor, text: answer.state, value: answer.value, readAt: .now))
        }
        let state = ModuleState(data: try JSONValue(encoding: readings))
        return ModuleRefreshResult(revision: request.revision, data: ModuleData(state: state))
    }

    /// Turns the kept readings into cards.
    public func render(_ request: ModuleRequest) throws -> ModuleBoard {
        let readings = (try? request.data.state.data.decoded(as: [Reading].self)) ?? []
        guard case .number(let coldBelow) = setting("coldBelow", in: request) else { return ModuleBoard() }
        let cards = readings.map { reading in
            let isCold = reading.sensor == "Outside Temperature" && reading.value < coldBelow
            return ModuleCard(
                id: reading.sensor, sectionID: Self.id, eyebrow: [TextRun(reading.sensor)], title: reading.text,
                status: isCold && !request.isStale ? StatusLine(headline: "Cold out", tone: .pending) : nil,
                timestamp: Timestamp("Read", reading.readAt), isStale: request.isStale,
                actions: CardActions(pin: false, dismiss: false, addNote: false))
        }
        return ModuleBoard(cards: cards)
    }
}
```

ESPHome answers `/sensor/Outside Temperature` with `{"id": "sensor/Outside Temperature", "state": "19.8 °C", "value": 19.76666}`. Older firmware uses `/sensor/outside_temperature`. Open the address in a browser to see which one yours has.

### 2. Name it in the list

Add one line to `Sources/StowSampleExtension/BuiltInModules.swift`:

```swift
    public static let all: [any StowModule] = [
        SyntheticModule(),
        WeatherStationModule(),
    ]
```

The board and Settings show modules in this order.

### 3. Check it

```sh
swift test --filter BuiltInModules
```

This finds the mistakes that would leave a module off the board, such as an ID used twice or a setting whose default doesn't fit.

### 4. Try it

```sh
./scripts/build.sh Debug
open -n build/DerivedData/Debug/Build/Products/Debug/Stow.app --args --stow-testing-state /tmp/stow-try
```

`--stow-testing-state` keeps this copy's notes and settings in the folder you name, away from your own. Turn the module on under Settings → **Modules**.

macOS can ask whether Stow may find devices on your local network. Choose **Allow** for a device at home. Plain `http://` works for a `.local` name or an IP address, as checked on macOS 26.5. For any other address, use `https://`, because macOS blocks plain `http://` there.

To use it every day, run `./scripts/package.sh`, quit Stow, unzip `build/Stow.zip`, and move Stow.app to Applications. Your own copy doesn't update itself: pull the repository and build again for a new version.

## How a module works

Stow calls a module at four moments:

| function | when | rules |
| --- | --- | --- |
| `refresh` | the module is turned on, a setting changes, its interval has passed, or you choose **Refresh board** | may use the network and take its time, up to its timeout |
| `render` | something the cards show has changed | runs on the main thread: quick, with no network or files |
| `apply` | a setting, pin, or filter changed, or details arrived | optional; as quick as `render` |
| `details` | a card is opened | optional; may use the network |

- **The manifest** is plain data Stow reads without running the module: its sections, settings, icon, and how often to refresh. `symbol` names the icon, from Apple's [SF Symbols](https://developer.apple.com/sf-symbols/); without one the module gets a puzzle piece. Stow checks every two minutes for modules whose `intervalSeconds` have passed, and asks again at the next check after a failure. With `onActivation`, it also refreshes when Stow comes forward, at most once a minute.
- **Settings** are a `toggle`, a `choice`, or a `number` with a range. Stow draws and saves them; `setting("coldBelow", in: request)` reads one.
- **Data** is what `refresh` returns and `render` gets back. `JSONValue(encoding:)` and `decoded(as:)` turn a type of your own into it and back. Its `state` is saved with the profile and goes into backups, and so do pins and dismissals, so the last cards show at launch, marked as old. Put what shouldn't be saved in `memory`. Saved data can come from an earlier version of your module: when it doesn't read, show no cards until the next refresh.
- **Cards** say what things mean, such as `failure` or `pending`, and Stow picks the color and icon, so a module fits every theme. A card has an ID, a title, and optional parts: a line above the title, a link, a status, an indicator, a date, a badge, an outline, details, and more links. `facts`, `links`, and `details` show once the card is opened, which needs `hasDetails` on the card. Set `hasDetails` in the manifest too if the module has a `details` function.
- **Old data must not look fresh.** While `request.isStale` is true, pass `isStale` on to each card and leave out any status that says how things stand now.
- **Errors**: throw `ModuleError.failed` with a sentence for people. The board shows it with the module's name.

### Limits

Stow refuses a board that breaks a limit, keeps the cards from before, and says which limit it was. Text is counted in bytes of UTF-8.

| part | limit |
| --- | --- |
| a refresh's interval | 60 seconds or more |
| a section's ID | 1 to 64 bytes, used once |
| cards on a board | 1,000 |
| a card's ID | 1 to 256 bytes, used once |
| a card's title | 1 to 1,024 bytes |
| the line above the title | 8 parts of 256 bytes each |
| a card's summary | 2,048 bytes |
| a card's links | 8, each an `http` or `https` address of up to 2,048 bytes |
| a card's details | 8 blocks of 500 rows, 1,024 bytes for each label and value, and 8,192 for a quote |

A detail row with a bad link only loses the link.

`SyntheticModule.swift`, the sample cards, is another complete example.

## What isn't there yet

- Settings has no text field for a module, so an address or a name goes in the file. Keep keys and passwords out of the file too, if you share it.
- `banners`, `wantsRefresh`, `linkPatterns`, and the `path` and `info` settings are part of the contract, but Stow doesn't use them yet. The same goes for the manifest's `stateVersion` and `reportsIdentity`, and for a facet's `title`, `noun`, and `ignoresCase`.
- Settings are saved with the profile and go into backups, so don't ask for something that belongs to one Mac.

## Trust

A module is ordinary Swift code that runs inside Stow with everything Stow can reach, including your notes. Stow is not sandboxed. Read a module's file before you add it, as you would any code you run. See [accessories](providers.md#portability-and-trust) for what the contract does and doesn't promise.
