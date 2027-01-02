// Zero-dependency Codable models aligned 1:1 with c10_server (/api/v1/*).

import Foundation

public enum C10ChargerState: String, Codable, Sendable {
    case unplugged
    case plugged
    case ac
    case dc
}

public enum C10BootAction: String, Codable, Sendable {
    case open
    case close
}

public enum C10ChargeAction: String, Codable, Sendable {
    case start
    case stop
    case unlockPlug = "unlock_plug"
}

public enum C10QuickClimateMode: String, Codable, Sendable {
    case cool
    case heat
    case auto

    /// The button the app should show for a cabin reading, or nil when it is already at target.
    public static func suggested(cabinTempC: Double?, targetTempC: Double = 21) -> C10QuickClimateMode? {
        guard let cabin = cabinTempC else { return nil }
        if abs(cabin - targetTempC) <= 0.5 { return nil }
        return cabin > targetTempC ? .cool : .heat
    }
}

public struct C10VehicleSummary: Codable, Sendable, Equatable {
    public let vinMasked: String
    public let nickname: String
    public let carType: String?
    public let paintColor: String

    enum CodingKeys: String, CodingKey {
        case vinMasked = "vin_masked"
        case nickname
        case carType = "car_type"
        case paintColor = "paint_color"
    }
}

public struct C10BatteryDTO: Codable, Sendable, Equatable {
    public let soc: Int?
    public let preciseSoc: Double?
    public let rangeKm: Int?
    public let chargeLimitPercent: Int
    public let chargerState: C10ChargerState
    public let chargeStateRaw: Int?
    public let powerKw: Double
    public let remainMinutes: Int?
    public let voltageV: Double?
    public let currentA: Double?
    public let healthyCharge: Bool?

    enum CodingKeys: String, CodingKey {
        case soc
        case preciseSoc = "precise_soc"
        case rangeKm = "range_km"
        case chargeLimitPercent = "charge_limit_percent"
        case chargerState = "charger_state"
        case chargeStateRaw = "charge_state_raw"
        case powerKw = "power_kw"
        case remainMinutes = "remain_minutes"
        case voltageV = "voltage_v"
        case currentA = "current_a"
        case healthyCharge = "healthy_charge"
    }
}

public struct C10SecurityDTO: Codable, Sendable, Equatable {
    public let locked: Bool
    public let bootOpen: Bool
    public let doorsOpen: Bool
    public let sentryMode: Bool?

    enum CodingKeys: String, CodingKey {
        case locked
        case bootOpen = "boot_open"
        case doorsOpen = "doors_open"
        case sentryMode = "sentry_mode"
    }
}

public struct C10ClimateDTO: Codable, Sendable, Equatable {
    public let active: Bool
    public let interiorTempC: Double?
    public let outdoorTempC: Double?
    public let targetTempC: Double?

    enum CodingKeys: String, CodingKey {
        case active
        case interiorTempC = "interior_temp_c"
        case outdoorTempC = "outdoor_temp_c"
        case targetTempC = "target_temp_c"
    }
}

public struct C10TiresDTO: Codable, Sendable, Equatable {
    public let flKpa: Double?
    public let frKpa: Double?
    public let rlKpa: Double?
    public let rrKpa: Double?
    public let flPsi: Double?
    public let frPsi: Double?
    public let rlPsi: Double?
    public let rrPsi: Double?
    public let allOk: Bool

    enum CodingKeys: String, CodingKey {
        case flKpa = "fl_kpa"
        case frKpa = "fr_kpa"
        case rlKpa = "rl_kpa"
        case rrKpa = "rr_kpa"
        case flPsi = "fl_psi"
        case frPsi = "fr_psi"
        case rlPsi = "rl_psi"
        case rrPsi = "rr_psi"
        case allOk = "all_ok"
    }
}

public struct C10DrivingDTO: Codable, Sendable, Equatable {
    public let odometerKm: Double?
    public let speedKmh: Double?
    public let ignitionOn3: Bool
    public let gear: Int?

    enum CodingKeys: String, CodingKey {
        case odometerKm = "odometer_km"
        case speedKmh = "speed_kmh"
        case ignitionOn3 = "ignition_on3"
        case gear
    }
}

public struct C10LocationDTO: Codable, Sendable, Equatable {
    public let lat: Double?
    public let lon: Double?
    public let hemisphereGuarded: Bool

    enum CodingKeys: String, CodingKey {
        case lat
        case lon
        case hemisphereGuarded = "hemisphere_guarded"
    }
}

public struct C10FreshnessDTO: Codable, Sendable, Equatable {
    public let collectTimeUtc: String?
    public let collectTimeNz: String
    public let ageSeconds: Int?
    public let isStale: Bool
    public let warning: String?

    enum CodingKeys: String, CodingKey {
        case collectTimeUtc = "collect_time_utc"
        case collectTimeNz = "collect_time_nz"
        case ageSeconds = "age_seconds"
        case isStale = "is_stale"
        case warning
    }
}

public struct C10CapabilitiesDTO: Codable, Sendable, Equatable {
    public let canWrite: Bool
    public let reason: String?

    enum CodingKeys: String, CodingKey {
        case canWrite = "can_write"
        case reason
    }
}

public enum C10RucAlertLevel: String, Codable, Sendable {
    case ok
    case warning
    case critical
    case overdue
    case unconfigured
}

public struct C10RucSummaryDTO: Codable, Sendable, Equatable {
    public let plate: String?
    public let odometerKm: Double?
    public let licensedToKm: Int?
    public let blockStartKm: Int?
    public let remainingKm: Double?
    public let progressPercent: Double?
    public let dailyAvgKm: Double?
    public let estimatedDaysLeft: Double?
    public let warnKm: Int
    public let criticalKm: Int
    public let alertLevel: C10RucAlertLevel
    public let shouldNotify: Bool
    public let alertTitle: String
    public let alertMessage: String
    public let nztaBuyUrl: String

    enum CodingKeys: String, CodingKey {
        case plate
        case odometerKm = "odometer_km"
        case licensedToKm = "licensed_to_km"
        case blockStartKm = "block_start_km"
        case remainingKm = "remaining_km"
        case progressPercent = "progress_percent"
        case dailyAvgKm = "daily_avg_km"
        case estimatedDaysLeft = "estimated_days_left"
        case warnKm = "warn_km"
        case criticalKm = "critical_km"
        case alertLevel = "alert_level"
        case shouldNotify = "should_notify"
        case alertTitle = "alert_title"
        case alertMessage = "alert_message"
        case nztaBuyUrl = "nzta_buy_url"
    }
}

public struct C10RucQuoteDTO: Codable, Sendable, Identifiable, Equatable {
    public var id: Int { units1000Km }
    public let units1000Km: Int
    public let distanceKm: Int
    public let rucCostNzd: Double
    public let adminFeeNzd: Double
    public let totalNzd: Double
    public let effectivePer1000KmNzd: Double

    enum CodingKeys: String, CodingKey {
        case units1000Km = "units_1000km"
        case distanceKm = "distance_km"
        case rucCostNzd = "ruc_cost_nzd"
        case adminFeeNzd = "admin_fee_nzd"
        case totalNzd = "total_nzd"
        case effectivePer1000KmNzd = "effective_per_1000km_nzd"
    }
}

public struct C10RucPurchaseDTO: Codable, Sendable, Identifiable, Equatable {
    public let id: Int
    public let purchasedAtUtc: String
    public let purchasedAtNz: String
    public let units1000Km: Int
    public let startKm: Int
    public let endKm: Int
    public let costNzd: Double
    public let adminFeeNzd: Double
    public let totalNzd: Double
    public let licenceNumber: String?
    public let source: String
    public let notes: String?

    enum CodingKeys: String, CodingKey {
        case id
        case purchasedAtUtc = "purchased_at_utc"
        case purchasedAtNz = "purchased_at_nz"
        case units1000Km = "units_1000km"
        case startKm = "start_km"
        case endKm = "end_km"
        case costNzd = "cost_nzd"
        case adminFeeNzd = "admin_fee_nzd"
        case totalNzd = "total_nzd"
        case licenceNumber = "licence_number"
        case source
        case notes
    }
}

public struct C10RucStatusResponse: Codable, Sendable, Equatable {
    public let summary: C10RucSummaryDTO
    public let quotes: [C10RucQuoteDTO]
    public let purchases: [C10RucPurchaseDTO]
    public let ratePer1000KmNzd: Double
    public let adminFeeNzd: Double

    enum CodingKeys: String, CodingKey {
        case summary
        case quotes
        case purchases
        case ratePer1000KmNzd = "rate_per_1000km_nzd"
        case adminFeeNzd = "admin_fee_nzd"
    }
}

public struct C10VehicleStatusResponse: Codable, Sendable, Equatable {
    public let mode: String
    public let polledAtUtc: String
    public let vehicle: C10VehicleSummary
    public let battery: C10BatteryDTO
    public let security: C10SecurityDTO
    public let climate: C10ClimateDTO
    public let tires: C10TiresDTO
    public let driving: C10DrivingDTO
    public let location: C10LocationDTO
    public let freshness: C10FreshnessDTO
    public let capabilities: C10CapabilitiesDTO
    public let ruc: C10RucSummaryDTO?

    enum CodingKeys: String, CodingKey {
        case mode
        case polledAtUtc = "polled_at_utc"
        case vehicle
        case battery
        case security
        case climate
        case tires
        case driving
        case location
        case freshness
        case capabilities
        case ruc
    }
}

public struct C10CommandResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let action: String
    public let vinMasked: String
    public let latencyMs: Int
    public let warning: String?
    public let status: C10VehicleStatusResponse?

    enum CodingKeys: String, CodingKey {
        case ok
        case action
        case vinMasked = "vin_masked"
        case latencyMs = "latency_ms"
        case warning
        case status
    }
}

public struct C10TripRecordDTO: Codable, Sendable, Identifiable, Equatable {
    public let id: Int
    public let status: String
    public let startedAtUtc: String
    public let startedAtNz: String
    public let endedAtUtc: String?
    public let endedAtNz: String?
    public let startOdometerKm: Double?
    public let endOdometerKm: Double?
    public let distanceKm: Double
    public let startSoc: Double?
    public let endSoc: Double?
    public let energyUsedKwh: Double
    public let efficiencyKwhPer100km: Double?
    public let startLat: Double?
    public let startLon: Double?
    public let endLat: Double?
    public let endLon: Double?
    public let label: String
    public let source: String

    enum CodingKeys: String, CodingKey {
        case id
        case status
        case startedAtUtc = "started_at_utc"
        case startedAtNz = "started_at_nz"
        case endedAtUtc = "ended_at_utc"
        case endedAtNz = "ended_at_nz"
        case startOdometerKm = "start_odometer_km"
        case endOdometerKm = "end_odometer_km"
        case distanceKm = "distance_km"
        case startSoc = "start_soc"
        case endSoc = "end_soc"
        case energyUsedKwh = "energy_used_kwh"
        case efficiencyKwhPer100km = "efficiency_kwh_per_100km"
        case startLat = "start_lat"
        case startLon = "start_lon"
        case endLat = "end_lat"
        case endLon = "end_lon"
        case label
        case source
    }
}

public struct C10DailyMileageDTO: Codable, Sendable, Identifiable, Equatable {
    public var id: String { day }
    public let day: String
    public let odometerKm: Double?
    public let mileageKm: Double
    public let energyKwh: Double

    enum CodingKeys: String, CodingKey {
        case day
        case odometerKm = "odometer_km"
        case mileageKm = "mileage_km"
        case energyKwh = "energy_kwh"
    }
}

public struct C10TripsResponse: Codable, Sendable, Equatable {
    public let trips: [C10TripRecordDTO]
    public let dailyCloud: [C10DailyMileageDTO]
    public let summary7dKm: Double
    public let summary7dAvgEff: Double?
    public let summary30dKm: Double

    enum CodingKeys: String, CodingKey {
        case trips
        case dailyCloud = "daily_cloud"
        case summary7dKm = "summary_7d_km"
        case summary7dAvgEff = "summary_7d_avg_eff"
        case summary30dKm = "summary_30d_km"
    }
}

public struct C10ChargeSessionDTO: Codable, Sendable, Identifiable, Equatable {
    public let id: Int
    public let status: String
    public let startedAtUtc: String
    public let startedAtNz: String
    public let endedAtUtc: String?
    public let endedAtNz: String?
    public let chargeType: String
    public let startSoc: Double?
    public let endSoc: Double?
    public let energyKwh: Double
    public let peakKw: Double
    public let chargeLimitPercent: Int?
    public let costNzd: Double
    public let locationLabel: String
    public let source: String

    enum CodingKeys: String, CodingKey {
        case id
        case status
        case startedAtUtc = "started_at_utc"
        case startedAtNz = "started_at_nz"
        case endedAtUtc = "ended_at_utc"
        case endedAtNz = "ended_at_nz"
        case chargeType = "charge_type"
        case startSoc = "start_soc"
        case endSoc = "end_soc"
        case energyKwh = "energy_kwh"
        case peakKw = "peak_kw"
        case chargeLimitPercent = "charge_limit_percent"
        case costNzd = "cost_nzd"
        case locationLabel = "location_label"
        case source
    }
}

public struct C10ChargesResponse: Codable, Sendable, Equatable {
    public let charges: [C10ChargeSessionDTO]
    public let monthTotalKwh: Double
    public let monthTotalNzd: Double
    public let cloudSyncStatus: String
    public let activeLimitPercent: Int

    enum CodingKeys: String, CodingKey {
        case charges
        case monthTotalKwh = "month_total_kwh"
        case monthTotalNzd = "month_total_nzd"
        case cloudSyncStatus = "cloud_sync_status"
        case activeLimitPercent = "active_limit_percent"
    }
}

public struct C10AuditEntryDTO: Codable, Sendable, Identifiable, Equatable {
    public let id: Int
    public let createdAtUtc: String
    public let createdAtNz: String
    public let method: String
    public let action: String
    public let vinMasked: String
    public let ok: Bool
    public let latencyMs: Int
    public let detail: String?

    enum CodingKeys: String, CodingKey {
        case id
        case createdAtUtc = "created_at_utc"
        case createdAtNz = "created_at_nz"
        case method
        case action
        case vinMasked = "vin_masked"
        case ok
        case latencyMs = "latency_ms"
        case detail
    }
}

public struct C10HealthResponse: Codable, Sendable, Equatable {
    public let status: String
    public let mode: String
    public let pollerRunning: Bool
    public let authEnabled: Bool
    public let lastPolledUtc: String?
    public let lastCollectNz: String?
    public let isStale: Bool
    public let cloudChargeSyncStatus: String
    public let counts: [String: Int]

    enum CodingKeys: String, CodingKey {
        case status
        case mode
        case pollerRunning = "poller_running"
        case authEnabled = "auth_enabled"
        case lastPolledUtc = "last_polled_utc"
        case lastCollectNz = "last_collect_nz"
        case isStale = "is_stale"
        case cloudChargeSyncStatus = "cloud_charge_sync_status"
        case counts
    }
}

public enum C10NZDateFormatting {
    public static let aucklandTimeZone = TimeZone(identifier: "Pacific/Auckland") ?? .current

    /// Format a UTC ISO-8601 string from the server strictly in Pacific/Auckland (NZST/NZDT).
    public static func formatAuckland(utcISO: String) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        guard let date = fractional.date(from: utcISO) ?? standard.date(from: utcISO) else {
            return utcISO
        }
        let display = DateFormatter()
        display.timeZone = aucklandTimeZone
        display.locale = Locale(identifier: "en_NZ")
        display.dateFormat = "d MMM yyyy, HH:mm zzz"
        return display.string(from: date)
    }
}
