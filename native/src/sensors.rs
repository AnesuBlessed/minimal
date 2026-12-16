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

fn devices(root: &Path, prefix: &str) -> Vec<std::path::PathBuf> {
    let mut paths: Vec<_> = fs::read_dir(root)
        .into_iter()
        .flatten()
        .flatten()
        .filter(|entry| {
            entry
                .file_name()
                .to_string_lossy()
                .strip_prefix(prefix)
                .is_some_and(|id| !id.is_empty() && id.bytes().all(|b| b.is_ascii_digit()))
        })
        .map(|entry| entry.path())
        .collect();
    paths.sort();
    paths
}

/// Zone numbers are assigned at boot. ACPI zones can describe the chassis
/// and GPU hwmon devices can also have a temp1_input.
fn thermal_in(thermal_root: &Path, hwmon_root: &Path) -> String {
    let mut unlabelled = None;
    for (root, prefix, label, input) in [
        (thermal_root, "thermal_zone", "type", "temp"),
        (hwmon_root, "hwmon", "name", "temp1_input"),
    ] {
        for dir in devices(root, prefix) {
            let path = dir.join(input);
            if !path.is_file() {
                continue;
            }
            let kind = fs::read_to_string(dir.join(label)).unwrap_or_default();
            match kind.trim() {
                "x86_pkg_temp" | "cpu-thermal" | "cpu_thermal" | "coretemp" | "k10temp"
                | "zenpower" | "k8temp" => return path.display().to_string(),
                "" if unlabelled.is_none() => unlabelled = Some(path),
                _ => {}
            }
        }
    }
    unlabelled
        .map(|path| path.display().to_string())
        .unwrap_or_default()
}

/// Both readings must belong to the same graphics card.
fn gpu_paths(drm: &Path) -> (String, String) {
    for card in devices(drm, "card") {
        let device = card.join("device");
        let busy = device.join("gpu_busy_percent");
        let temp = devices(&device.join("hwmon"), "hwmon")
            .into_iter()
            .map(|dir| dir.join("temp1_input"))
            .find(|path| path.is_file());
        if temp.is_some() || busy.is_file() {
            return (
                temp.map(|p| p.display().to_string()).unwrap_or_default(),
                if busy.is_file() {
                    busy.display().to_string()
                } else {
                    String::new()
                },
            );
        }
    }
    Default::default()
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

/// Missing sensors are represented by empty paths.
pub fn sensors() -> Result<(), String> {
    let (gpu_thermal, gpu_load) = gpu_paths(Path::new("/sys/class/drm"));
    println!(
        "{}",
        serde_json::json!({
            "thermal": thermal_path(), "battery": battery_path(),
            "gpuThermal": gpu_thermal, "gpuLoad": gpu_load
        })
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
    fn cpu_package_wins_over_acpi_and_graphics_sensors() {
        let dir = scratch("package");
        let thermal = dir.join("thermal");
        let hwmon = dir.join("hwmon");
        touch(&thermal.join("thermal_zone0/temp"));
        fs::write(thermal.join("thermal_zone0/type"), "acpitz\n").unwrap();
        touch(&hwmon.join("hwmon0/temp1_input"));
        fs::write(hwmon.join("hwmon0/name"), "amdgpu").unwrap();
        assert_eq!(thermal_in(&thermal, &hwmon), "");
        touch(&hwmon.join("hwmon1/temp1_input"));
        fs::write(hwmon.join("hwmon1/name"), "coretemp").unwrap();
        assert_eq!(
            thermal_in(&thermal, &hwmon),
            hwmon.join("hwmon1/temp1_input").display().to_string()
        );
        touch(&thermal.join("thermal_zone1/temp"));
        fs::write(thermal.join("thermal_zone1/type"), "x86_pkg_temp\n").unwrap();
        assert_eq!(
            thermal_in(&thermal, &hwmon),
            thermal.join("thermal_zone1/temp").display().to_string()
        );
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn gpu_paths_ignore_connectors_and_do_not_mix_cards() {
        let dir = scratch("graphics");
        touch(&dir.join("card0-HDMI-A-1/device/gpu_busy_percent"));
        let temp = dir.join("card1/device/hwmon/hwmon3/temp1_input");
        touch(&temp);
        touch(&dir.join("card2/device/gpu_busy_percent"));
        assert_eq!(gpu_paths(&dir), (temp.display().to_string(), String::new()));
        fs::remove_dir_all(dir).unwrap();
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
