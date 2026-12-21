import Foundation

/// One reading from the station's BME280 sensor.
struct Reading: Codable, Sendable {
    let time: Date
    let celsius: Double
    let humidity: Double   // percent
    let pressure: Double   // hPa

    /// Dew point with the Magnus formula.
    var dewPoint: Double {
        let a = 17.62, b = 243.12
        let gamma = (a * celsius) / (b + celsius) + log(humidity / 100)
        return (b * gamma) / (a - gamma)
    }
}

actor Station {
    private var readings: [Reading] = []

    func record(_ reading: Reading) {
        readings.append(reading)
        if readings.count > 1_440 { readings.removeFirst() }   // one day, one a minute
    }

    func average(over minutes: Int = 60) -> Double? {
        let recent = readings.suffix(minutes)
        guard !recent.isEmpty else { return nil }
        return recent.map(\.celsius).reduce(0, +) / Double(recent.count)
    }
}
