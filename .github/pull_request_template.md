<!--
Keep pull requests reviewable: CONTRIBUTING.md asks for the same three facts.
Delete a section that genuinely does not apply rather than leaving it empty.
-->

## What changed

<!-- One or two sentences. Link the issue if there is one. -->

## How it was tested

- [ ] `./scripts/test.sh` passes locally
- [ ] Tested on a real Hyprland desktop <!-- say which parts -->
- [ ] Only tested against mocks <!-- say which parts -->

Details:

<!-- Which suites ran, what was verified by hand, hardware/compositor versions
     if the change is hardware- or compositor-sensitive, and anything that is
     still unverified. Simulated tests and syntax checks are not proof of live
     behaviour; say so rather than implying otherwise. -->

## Checklist

- [ ] Every new QML file is registered in its `qmldir` (`tests/qml-tests.sh`)
- [ ] No Python added outside `tools/` (`scripts/check.sh`)
- [ ] Shell scripts pass `shellcheck -S warning`; Rust passes `cargo fmt` and `cargo clippy -D warnings`
- [ ] Configuration writes are atomic and back up before replacing user files
- [ ] `docs/` or `INSTALL.md` updated if behaviour, shortcuts or state paths changed
