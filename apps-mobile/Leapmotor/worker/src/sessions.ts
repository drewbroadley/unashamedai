// Works out trips and charging sessions from one status report to the next.
import type { Store } from "./store.ts";
import { type Json, round } from "./util.ts";

const MIN_TRIP_KM = 0.3;
const charge = (s: Json): number | null => s.battery.precise_soc ?? s.battery.soc;

/** A report's time, or null if it's stale or this engine has already handled it. */
function newFrame(s: Json, store: Store, key: string): string | null {
  if (s.freshness.is_stale) return null;
  const frame = s.freshness.collect_time_utc ?? s.polled_at_utc;
  if (store.get(key) === frame) return null;
  store.set(key, frame);
  return frame;
}

export function recordTrip(s: Json, store: Store, batteryKwh: number): void {
  const frame = newFrame(s, store, "trip_engine_last_frame");
  if (!frame) return;
  const previous = store.get<number>("trip_engine_last_odo"), odometer: number | null = s.driving.odometer_km;
  if (odometer !== null) store.set("trip_engine_last_odo", odometer);
  const soc = charge(s), speed = s.driving.speed_kmh ?? 0, ignition = s.driving.ignition_on3;
  const moving = ignition || speed > 1, parked = !ignition && speed <= 0.5;
  const { lat, lon } = s.location;
  const trip = store.open("trips");

  if (!trip) {
    const jumped = odometer !== null && previous !== null && odometer - previous >= 0.4;
    if (!moving && !jumped) return;
    const start = jumped ? previous : odometer;
    const closed = parked && jumped; // the whole trip happened between two reports
    store.insert("trips", {
      status: closed ? "closed" : "open", started_at_utc: frame, ended_at_utc: closed ? frame : null,
      start_odometer_km: start, end_odometer_km: jumped ? odometer : start, distance_km: jumped ? round(odometer - previous, 1) : 0,
      start_soc: soc, end_soc: soc, start_lat: lat, start_lon: lon, end_lat: lat, end_lon: lon,
      label: moving ? "Active Drive" : "Recorded Drive", source: "local_poller",
    });
    return;
  }

  const end = odometer ?? trip.end_odometer_km, endSoc = soc ?? trip.end_soc;
  const km = trip.start_odometer_km !== null && end !== null ? round(Math.max(0, end - trip.start_odometer_km), 1) : trip.distance_km;
  const kwh = trip.start_soc !== null && endSoc !== null ? round(Math.max(0, ((trip.start_soc - endSoc) / 100) * batteryKwh), 2) : trip.energy_used_kwh;
  if (parked && km < MIN_TRIP_KM) return store.deleteTrip(trip.id);
  store.update("trips", trip.id, {
    end_odometer_km: end, distance_km: km, end_soc: endSoc, energy_used_kwh: kwh,
    efficiency_kwh_per_100km: km >= 0.5 ? round((kwh / km) * 100, 1) : null,
    end_lat: lat ?? trip.end_lat, end_lon: lon ?? trip.end_lon,
    ...(parked ? { status: "closed", ended_at_utc: frame, label: "Recorded Drive" } : {}),
  });
}

export function recordCharge(s: Json, store: Store, batteryKwh: number, rates: { ac: number; dc: number }): void {
  const frame = newFrame(s, store, "charge_engine_last_frame");
  if (!frame) return;
  const b = s.battery, soc = charge(s), charging = b.charger_state === "ac" || b.charger_state === "dc";
  const label = (type: string) => type === "DC" ? "Public DC Fast Charger" : "Home Wallbox · AC";
  const open = store.open("charges");
  if (!open) {
    if (!charging) return;
    const type = b.charger_state === "dc" ? "DC" : "AC";
    store.insert("charges", {
      status: "open", started_at_utc: frame, charge_type: type, start_soc: soc, end_soc: soc, peak_kw: round(b.power_kw, 1),
      charge_limit_percent: b.charge_limit_percent, location_label: label(type), source: "local_poller",
    });
    return;
  }
  const type = b.charger_state === "dc" || open.charge_type === "DC" ? "DC" : "AC", endSoc = soc ?? open.end_soc;
  const kwh = open.start_soc !== null && endSoc !== null ? round(Math.max(0, ((endSoc - open.start_soc) / 100) * batteryKwh), 2) : open.energy_kwh;
  store.update("charges", open.id, {
    charge_type: type, end_soc: endSoc, energy_kwh: kwh, peak_kw: round(Math.max(open.peak_kw, b.power_kw), 1),
    charge_limit_percent: b.charge_limit_percent || open.charge_limit_percent, cost_nzd: round(kwh * (type === "DC" ? rates.dc : rates.ac), 2), location_label: label(type),
    ...(charging ? {} : { status: "closed", ended_at_utc: frame }),
  });
}
