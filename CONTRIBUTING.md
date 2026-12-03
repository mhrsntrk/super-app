# Contributing

Issues and pull requests are welcome.

## Before you start

- Read `AGENTS.md`: the build commands, the rules that are not style preferences, and the traps
  already hit.
- For anything visual, read `DESIGN.md`. The settings window and panels follow one visual system;
  new UI should use its tokens (`Ink`, `InkNS`) and components.
- Larger features: open an issue first. The non-goals in the README are firm.

## Making a change

1. `./build.sh` and `"build/Super App.app/Contents/MacOS/SuperApp" --run-tests` must pass.
2. Add a test for a bug fix or new logic in `Sources/Tests.swift`. Tests must not touch the real
   clipboard, shelf, settings or iCloud Drive.
3. For UI changes, render the affected screens (`--render-settings`, `--render-panels`,
   `--test-shelf`) in light and dark, and attach the images to the pull request.
4. Keep user-facing text plain: no em-dashes.

CI runs the same build and tests on every pull request.
