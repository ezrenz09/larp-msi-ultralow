// Standalone test against the real source schema; no dependencies or title code.
#[allow(dead_code)]
#[path = "../../crates/larp-game/src/settings.rs"]
mod settings;

fn validate(text: &str, page: settings::Page) -> usize {
    let mut seen = std::collections::HashSet::new();
    for line in text.lines() {
        let line = line.split([';', '#']).next().unwrap().trim();
        if line.is_empty() || line.starts_with('[') {
            continue;
        }
        let (key, value) = line.split_once('=').expect("key = value");
        let (key, value) = (key.trim(), value.trim());
        assert!(seen.insert(key), "duplicate key: {key}");
        let setting = settings::SETTINGS.iter().find(|s| s.key == key).expect(key);
        assert_eq!(setting.page, page, "wrong safety classification: {key}");
        assert!(
            setting.choices.iter().any(|c| c.text == value),
            "unsupported value: {key} = {value}"
        );
    }
    seen.len()
}

#[test]
fn presets_use_supported_choices_and_separate_untested_settings() {
    assert_eq!(
        validate(include_str!("ultra-low.ini"), settings::Page::Picture),
        11
    );
    assert!(
        validate(
            include_str!("experimental-low.ini"),
            settings::Page::Untested
        ) > 40
    );
    assert_eq!(validate(include_str!("recovery-low.ini"), settings::Page::Untested), 5);
}

#[test]
fn ultra_low_targets_real_30_fps_and_no_frame_generation() {
    let preset = include_str!("ultra-low.ini");
    for required in [
        "frame_rate = 30",
        "frame_generation = off",
        "resolution = 1280x720",
        "texture_detail = 2 levels down",
    ] {
        assert!(
            preset.lines().any(|line| line == required),
            "missing: {required}"
        );
    }
}
