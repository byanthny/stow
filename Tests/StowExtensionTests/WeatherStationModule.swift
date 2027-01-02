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

    public let descriptor = AccessoryDescriptor(id: id, name: "Weather station", apiVersion: 2, supportedSlots: [])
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
