//! Hardware sensor path discovery.
//!
//! Scans sysfs for the first readable thermal sensor (CPU temperature) and
//! battery capacity path. Replaces scripts/system-sensor-paths.sh: the same
//! sysfs walk, without spawning a shell or parsing JSON through jq.

use std::fs;
use std::path::Path;

/// Find the first readable thermal sensor path.
/// Checks /sys/class/thermal/thermal_zone*/temp, then
/// /sys/class/hwmon/hwmon*/temp1_input as a fallback.
fn thermal_path() -> String {
    if let Ok(entries) = fs::read_dir("/sys/class/thermal") {
        let mut zones: Vec<_> = entries
            .filter_map(|e| e.ok())
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .filter(|name| name.starts_with("thermal_zone"))
            .collect();
        zones.sort();
        for zone in zones {
            let candidate = format!("/sys/class/thermal/{zone}/temp");
            if Path::new(&candidate).is_file() {
                return candidate;
            }
        }
    }
    // hwmon fallback: hwmon0/temp1_input, hwmon1/temp1_input, ...
    if let Ok(entries) = fs::read_dir("/sys/class/hwmon") {
        let mut hwmons: Vec<_> = entries
            .filter_map(|e| e.ok())
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        hwmons.sort();
        for hwmon in hwmons {
            let candidate = format!("/sys/class/hwmon/{hwmon}/temp1_input");
            if Path::new(&candidate).is_file() {
                return candidate;
            }
        }
    }
    String::new()
}

/// Find the first battery capacity directory.
/// Returns the parent directory of BAT*/capacity (so the service can read
/// other battery attributes from the same dir).
fn battery_path() -> String {
    if let Ok(entries) = fs::read_dir("/sys/class/power_supply") {
        let mut batts: Vec<_> = entries
            .filter_map(|e| e.ok())
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .filter(|name| name.starts_with("BAT"))
            .collect();
        batts.sort();
        for batt in batts {
            let candidate = format!("/sys/class/power_supply/{batt}/capacity");
            if Path::new(&candidate).is_file() {
                return format!("/sys/class/power_supply/{batt}");
            }
        }
    }
    String::new()
}

/// Print sensor paths as JSON: {"thermal":"...","battery":"..."}
pub fn sensors() -> Result<(), String> {
    let thermal = thermal_path();
    let battery = battery_path();
    // JSON is simple enough to hand-build; the values are path strings with
    // no characters that need escaping.
    println!(
        "{{\"thermal\":\"{}\",\"battery\":\"{}\"}}",
        thermal.replace('\\', "\\\\"),
        battery.replace('\\', "\\\\")
    );
    Ok(())
}
