//! Hardware sensor path discovery.
//!
//! Scans sysfs for the first readable thermal sensor (CPU temperature) and
//! battery capacity path. Replaces scripts/system-sensor-paths.sh: the same
//! sysfs walk, without spawning a shell or parsing JSON through jq.

use std::fs;
use std::path::Path;

const THERMAL_ROOT: &str = "/sys/class/thermal";
const HWMON_ROOT: &str = "/sys/class/hwmon";
const POWER_SUPPLY_ROOT: &str = "/sys/class/power_supply";

/// Find the first readable thermal sensor path under the given roots.
/// Checks thermal_zone*/temp, then hwmon*/temp1_input as a fallback.
fn thermal_in(thermal_root: &Path, hwmon_root: &Path) -> String {
    if let Ok(entries) = fs::read_dir(thermal_root) {
        let mut zones: Vec<_> = entries
            .filter_map(|e| e.ok())
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .filter(|name| name.starts_with("thermal_zone"))
            .collect();
        zones.sort();
        for zone in zones {
            let candidate = thermal_root.join(&zone).join("temp");
            if candidate.is_file() {
                return candidate.to_string_lossy().into_owned();
            }
        }
    }
    // hwmon fallback: hwmon0/temp1_input, hwmon1/temp1_input, ...
    if let Ok(entries) = fs::read_dir(hwmon_root) {
        let mut hwmons: Vec<_> = entries
            .filter_map(|e| e.ok())
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        hwmons.sort();
        for hwmon in hwmons {
            let candidate = hwmon_root.join(&hwmon).join("temp1_input");
            if candidate.is_file() {
                return candidate.to_string_lossy().into_owned();
            }
        }
    }
    String::new()
}

/// Find the first readable thermal sensor path.
fn thermal_path() -> String {
    thermal_in(Path::new(THERMAL_ROOT), Path::new(HWMON_ROOT))
}

/// Find the first battery capacity directory under the given root.
/// Returns the parent directory of BAT*/capacity (so the service can read
/// other battery attributes from the same dir).
fn battery_in(power_root: &Path) -> String {
    if let Ok(entries) = fs::read_dir(power_root) {
        let mut batts: Vec<_> = entries
            .filter_map(|e| e.ok())
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .filter(|name| name.starts_with("BAT"))
            .collect();
        batts.sort();
        for batt in batts {
            let dir = power_root.join(&batt);
            if dir.join("capacity").is_file() {
                return dir.to_string_lossy().into_owned();
            }
        }
    }
    String::new()
}

/// Find the first battery capacity directory.
fn battery_path() -> String {
    battery_in(Path::new(POWER_SUPPLY_ROOT))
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

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn scratch(name: &str) -> PathBuf {
        let dir =
            std::env::temp_dir().join(format!("minimal-sensors-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn touch(path: &Path) {
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, b"1\n").unwrap();
    }

    #[test]
    fn the_first_thermal_zone_with_a_temp_file_wins() {
        let dir = scratch("thermal");
        let thermal = dir.join("thermal");
        let hwmon = dir.join("hwmon");
        fs::create_dir_all(&thermal).unwrap();
        // Zone 0 has no temp file (unpopulated); zone 1 is readable.
        fs::create_dir_all(thermal.join("thermal_zone0")).unwrap();
        touch(&thermal.join("thermal_zone1/temp"));
        touch(&thermal.join("thermal_zone2/temp"));

        assert_eq!(
            thermal_in(&thermal, &hwmon),
            thermal
                .join("thermal_zone1/temp")
                .to_string_lossy()
                .into_owned()
        );
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn unrelated_entries_under_thermal_are_ignored() {
        let dir = scratch("thermal-names");
        let thermal = dir.join("thermal");
        let hwmon = dir.join("hwmon");
        // cooling_device* is not a sensor, and a temp directory is not a file.
        touch(&thermal.join("cooling_device0/temp"));
        fs::create_dir_all(thermal.join("thermal_zone0/temp")).unwrap();
        touch(&hwmon.join("hwmon0/temp1_input"));

        assert_eq!(
            thermal_in(&thermal, &hwmon),
            hwmon
                .join("hwmon0/temp1_input")
                .to_string_lossy()
                .into_owned()
        );
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn hwmon_is_the_fallback_when_no_thermal_zone_answers() {
        let dir = scratch("hwmon");
        let thermal = dir.join("missing-thermal");
        let hwmon = dir.join("hwmon");
        touch(&hwmon.join("hwmon0/name"));
        touch(&hwmon.join("hwmon1/temp1_input"));

        assert_eq!(
            thermal_in(&thermal, &hwmon),
            hwmon
                .join("hwmon1/temp1_input")
                .to_string_lossy()
                .into_owned()
        );
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn no_sensor_at_all_is_an_empty_string() {
        let dir = scratch("none");
        let empty = dir.join("empty");
        fs::create_dir_all(&empty).unwrap();

        assert_eq!(thermal_in(&empty, &empty), "");
        assert_eq!(thermal_in(&dir.join("absent"), &dir.join("absent")), "");
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn the_first_battery_with_a_capacity_file_wins() {
        let dir = scratch("battery");
        let power = dir.join("power_supply");
        // AC is not a battery; BAT0 has no capacity file (a UPS without it).
        touch(&power.join("AC/capacity"));
        fs::create_dir_all(power.join("BAT0")).unwrap();
        touch(&power.join("BAT1/capacity"));
        touch(&power.join("BAT2/capacity"));

        assert_eq!(
            battery_in(&power),
            power.join("BAT1").to_string_lossy().into_owned()
        );
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn no_battery_is_an_empty_string() {
        let dir = scratch("no-battery");
        let power = dir.join("power_supply");
        touch(&power.join("AC/online"));
        touch(&power.join("hidpp_battery_0/capacity"));

        assert_eq!(battery_in(&power), "");
        assert_eq!(battery_in(&dir.join("absent")), "");
        fs::remove_dir_all(dir).unwrap();
    }
}
