import Foundation

/// Live power readings from the SMC. The battery registry entry only refreshes
/// about once a minute; these keys change every second.
public struct LiveReading: Equatable, Sendable {
    /// PDTR: power in from the adapter, watts.
    public var inputWatts: Double
    /// Whole-system power as the SMC's PSTR reports it. No longer read (0 from
    /// `LiveSensors`): the Mac's draw is derived from input and battery in
    /// `merging`, and PSTR settles at a different speed (2026-11-05).
    public var systemWatts: Double
    /// B0AV / B0AC: battery voltage and current, positive while charging.
    public var batteryVolts: Double
    public var batteryAmps: Double
    /// TB0T: battery temperature, °C.
    public var temperature: Double?

    public init(inputWatts: Double, systemWatts: Double, batteryVolts: Double, batteryAmps: Double, temperature: Double?) {
        self.inputWatts = inputWatts
        self.systemWatts = systemWatts
        self.batteryVolts = batteryVolts
        self.batteryAmps = batteryAmps
        self.temperature = temperature
    }
}

public final class LiveSensors {
    private let smc: SMC

    public init?() {
        guard let smc = SMC(), smc.double("PDTR") != nil, smc.double("B0AV") != nil, smc.double("B0AC") != nil else { return nil }
        self.smc = smc
    }

    /// Four keys, one SMC round trip each (see `SMC.raw`).
    public func read() -> LiveReading? {
        guard let mv = smc.double("B0AV"), let ma = smc.double("B0AC") else { return nil }
        return LiveReading(
            inputWatts: max(0, smc.double("PDTR") ?? 0),
            systemWatts: 0,
            batteryVolts: mv / 1000,
            batteryAmps: ma / 1000,
            temperature: smc.double("TB0T")
        )
    }

    /// Charge left as a percentage of a full charge, to a few hundredths:
    /// remaining over full capacity in mAh (B0RM, B0FC). It runs a few points
    /// below the menu bar's percentage, so use it for differences only.
    public func level() -> Double? {
        guard let left = smc.double("B0RM"), let full = smc.double("B0FC"), full > 0 else { return nil }
        return left / full * 100
    }

    /// The display backlight's key moved between chip generations: PDBR on
    /// M1 and M4, PBwo on M5, PBLR on M6 (from Stats' sensor list). On an M1
    /// Pro, dimming by a quarter took PDBR from 4.4 to 3.0 W, and four busy
    /// cores took PHPC from 9 to 21 W with the whole Mac up by as much
    /// (2026-12-23). PU1R and PU2R are the ports; not tried with a device.
    public func breakdown() -> PowerBreakdown {
        let ports = ["PU1R", "PU2R"].compactMap(smc.double)
        return PowerBreakdown(
            chip: smc.double("PHPC").flatMap { $0 > 0 ? $0 : nil },
            display: ["PDBR", "PBwo", "PBLR"].lazy.compactMap(smc.double).first { $0 > 0 },
            usb: ports.isEmpty ? nil : ports.reduce(0) { $0 + max(0, $1) })
    }
}

extension PowerSnapshot {
    /// This snapshot with live power and a state worked out from it. Percent,
    /// adapter and capacity stay from the registry; they change slowly.
    public func merging(_ live: LiveReading, date: Date = Date()) -> PowerSnapshot {
        var s = self
        s.date = date
        // Live input decides: the registry lags plugging and unplugging by up to a minute.
        s.externalConnected = live.inputWatts > 0.5
        s.inputWatts = s.externalConnected ? live.inputWatts : 0
        s.batteryVolts = live.batteryVolts
        s.batteryAmps = live.batteryAmps
        s.batteryWatts = live.batteryVolts * live.batteryAmps
        // The Mac's own draw is what comes in minus what goes into the battery,
        // the same definition as the registry's SystemLoad (SystemPowerIn −
        // BatteryPower, exact to the mW on 2026-11-05). PSTR settles at a
        // different speed than PDTR, so adding it to the battery overshot
        // the input by up to 4 W. On battery the Mac draws what the battery gives.
        s.systemWatts = s.externalConnected ? max(0, s.inputWatts - s.batteryWatts) : max(0, -s.batteryWatts)
        // Conversion loss is not derivable from these; keep the registry's
        // AdapterEfficiencyLoss (updated once a minute).
        s.lossWatts = s.externalConnected ? lossWatts : 0
        s.temperature = live.temperature
        if !s.externalConnected {
            s.state = .onBattery
        } else if s.batteryWatts > 0.3 {
            s.state = .charging
        } else if s.batteryWatts < -0.3 {
            // Plugged in but the adapter can't keep up.
            s.state = .assisting
        } else {
            s.state = percent >= 100 || state == .full ? .full : .paused
        }
        return s
    }
}
