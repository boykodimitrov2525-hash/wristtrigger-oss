# Contributing to WristTrigger

A camera compatibility report is useful even if only one feature works.
Use the [compatibility issue form](https://github.com/boykodimitrov2525-hash/wristtrigger-oss/issues/new?template=compatibility.yml) to describe your camera, firmware, host OS,
connection type and observations. Remove personal identifiers, login details,
network addresses and images. Follow [SECURITY.md](SECURITY.md) for private reports.

## Reviewing camera reports

- Start with [open issues](https://github.com/boykodimitrov2525-hash/wristtrigger-oss/issues) and [pull requests](https://github.com/boykodimitrov2525-hash/wristtrigger-oss/pulls). Prioritize unintended captures, stuck controls, loss of pairing and crashes.
- Check the build, firmware, transport and observed camera behavior. Ask only for missing details. A command acknowledgement alone cannot verify a saved photo.
- Link each usable report in [Compatibility](Docs/Compatibility.md#evidence-for-current-builds) with the tested feature, build and result. Distinguish tester reports from independent reproduction. Keep conflicting results visible.
- Reproduce failures with a small test when possible. Link the change to the issue and ask the reporter to retest the affected build before marking hardware behavior verified.

## Local checks

Use a Mac with Swift 6 or newer for Swift Testing. Run these commands from the
repository root. They use simulated responses and require no camera.

```sh
scripts/test.sh
swift run TriggerSelfCheck
scripts/test.sh -c release
swift run -c release TriggerSelfCheck
swift run --package-path Examples/Consumer Example
swift run --package-path Examples/Consumer CameraDemo --check
```

`scripts/test.sh` runs `swift test` and supplies the Swift Testing macro path
when using standalone Command Line Tools.

For changes to the watch app, widget, permissions or project settings, also run
the [unsigned simulator build](Docs/Release.md#unsigned-watch-build). Edit
`Config.xcconfig` for shared settings. Keep personal signing overrides in
`Local.xcconfig`. Generated icons and local overrides stay out of version control.

## Change guidelines

- Keep TriggerKit usable without SwiftUI, either watch target or a live camera.
  Document observable behavior and source compatibility for public API changes.
- Add a regression test for behavior changes. Use `Tests/TriggerKitTests` for
  Swift Testing and `Tools/TriggerSelfCheck` for the standalone checks.
- Exercise failure and cancellation paths. A stale input or a retry must never
  fire a new shot. Confirm that a release reaches the same camera as its press.
- For UI changes, check small screens, sideways layout, VoiceOver and reduced
  motion. Include the simulator or device tested in the pull request.
- Describe the problem, solution and checks completed. List skipped checks and
  distinguish simulated results from physical testing.

Only submit code you have permission to distribute under the [MIT license](LICENSE).
Identify upstream references and retain any applicable notices.
