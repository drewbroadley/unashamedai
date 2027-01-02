// Built-in demo data, decoded through the same Codable models the server uses.

import Foundation

struct DemoState {
    var locked = true
    var bootOpen = false
    var limit = 90
    var climateActive = false
}

enum DemoData {
    private static func decode<T: Decodable>(_ json: String) -> T? {
        try? JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    static func status(_ s: DemoState) -> C10VehicleStatusResponse? {
        decode("""
        {
          "mode": "demo",
          "polled_at_utc": "2026-12-20T09:10:00Z",
          "vehicle": {"vin_masked": "LFZB****DEMO", "nickname": "C10", "car_type": "C10", "paint_color": "jadeGreen"},
          "battery": {"soc": 78, "precise_soc": 78.4, "range_km": 329, "charge_limit_percent": \(s.limit),
                      "charger_state": "ac", "charge_state_raw": 2, "power_kw": 11.0, "remain_minutes": 65,
                      "voltage_v": 398.0, "current_a": 27.6, "healthy_charge": true},
          "security": {"locked": \(s.locked), "boot_open": \(s.bootOpen), "doors_open": false, "sentry_mode": false},
          "climate": {"active": \(s.climateActive), "interior_temp_c": \(s.climateActive ? 21.0 : 19.0), "outdoor_temp_c": 16.0, "target_temp_c": 21.0},
          "tires": {"fl_kpa": 250, "fr_kpa": 250, "rl_kpa": 243, "rr_kpa": 250,
                    "fl_psi": 36.3, "fr_psi": 36.3, "rl_psi": 35.2, "rr_psi": 36.3, "all_ok": true},
          "driving": {"odometer_km": 4812.0, "speed_kmh": 0, "ignition_on3": false, "gear": 0},
          "location": {"lat": -41.2127, "lon": 174.9080, "hemisphere_guarded": false},
          "freshness": {"collect_time_utc": "2026-12-20T09:09:48Z", "collect_time_nz": "20 Dec 2026, 22:09 NZDT",
                        "age_seconds": 12, "is_stale": false, "warning": null},
          "capabilities": {"can_write": true, "reason": null}
        }
        """)
    }

    static func trips() -> C10TripsResponse? {
        let rows: [(String, String, Double, Double, Double, Double)] = [
            ("Upper Hutt and back", "20 Dec, 19:05", 29.6, 4.9, 81, 74),
            ("Wellington CBD → Lower Hutt", "20 Dec, 17:42", 21.4, 3.5, 86, 81),
            ("Lower Hutt → Wellington CBD", "20 Dec, 08:05", 18.1, 3.5, 90, 86),
            ("Lower Hutt → Petone", "19 Dec, 14:20", 6.4, 1.0, 84, 83),
            ("Lower Hutt → Paraparaumu", "18 Dec, 09:30", 47.8, 8.6, 90, 78),
            ("Paraparaumu → Lower Hutt", "18 Dec, 16:10", 47.9, 7.4, 78, 67),
            ("Lower Hutt → Wellington CBD", "17 Dec, 08:02", 18.2, 2.9, 90, 86),
            ("Wellington CBD → Lower Hutt", "17 Dec, 17:35", 18.0, 3.6, 86, 81),
        ]
        let items = rows.enumerated().map { index, r in
            """
            {"id": \(index + 1), "status": "closed", "started_at_utc": "2026-12-20T00:00:00Z", "started_at_nz": "\(r.1)",
             "distance_km": \(r.2), "start_soc": \(r.4), "end_soc": \(r.5), "energy_used_kwh": \(r.3),
             "efficiency_kwh_per_100km": \(String(format: "%.1f", r.3 / r.2 * 100)), "label": "\(r.0)", "source": "demo"}
            """
        }.joined(separator: ",")
        return decode("""
        {"trips": [\(items)], "daily_cloud": [], "summary_7d_km": 207.4, "summary_7d_avg_eff": 17.1, "summary_30d_km": 1418.0}
        """)
    }

    static func charges() -> C10ChargesResponse? {
        let rows: [(String, String, String, Double, Double, Double, Double, Double)] = [
            ("Home wallbox", "Tonight, 21:50", "ac", 74, 78, 3.0, 11.0, 0.57),
            ("Home wallbox", "19 Dec, 22:15", "ac", 62, 90, 19.6, 11.0, 3.72),
            ("ChargeNet Kaiwharawhara", "15 Dec, 12:40", "dc", 31, 80, 34.2, 84.0, 27.02),
            ("Home wallbox", "13 Dec, 22:05", "ac", 58, 90, 22.4, 11.0, 4.26),
            ("Home wallbox", "11 Dec, 21:40", "ac", 64, 90, 18.2, 11.0, 3.46),
            ("Home wallbox", "9 Dec, 22:30", "ac", 60, 90, 21.0, 11.0, 3.99),
            ("ChargeNet Kaiwharawhara", "4 Dec, 13:15", "dc", 28, 77, 34.2, 82.0, 27.02),
            ("Home wallbox", "2 Dec, 22:10", "ac", 66, 90, 16.8, 11.0, 3.19),
        ]
        let items = rows.enumerated().map { index, r in
            """
            {"id": \(index + 1), "status": "\(index == 0 ? "open" : "closed")", "started_at_utc": "2026-12-20T00:00:00Z",
             "started_at_nz": "\(r.1)", "charge_type": "\(r.2)", "start_soc": \(r.3), "end_soc": \(r.4),
             "energy_kwh": \(r.5), "peak_kw": \(r.6), "charge_limit_percent": 90, "cost_nzd": \(r.7),
             "location_label": "\(r.0)", "source": "demo"}
            """
        }.joined(separator: ",")
        return decode("""
        {"charges": [\(items)], "month_total_kwh": 286.0, "month_total_nzd": 61.30, "cloud_sync_status": "demo", "active_limit_percent": 90}
        """)
    }
}
