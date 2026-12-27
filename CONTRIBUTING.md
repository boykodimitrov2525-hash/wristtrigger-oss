# Contributing to WristTrigger

A camera compatibility report is useful even if only one feature works.
Use the compatibility issue form to describe your camera, firmware, host OS,
connection type and observations. Remove personal identifiers, login details,
network addresses and images. Follow [SECURITY.md](SECURITY.md) for private reports.

## Local checks

Use a Mac with Swift 6 or newer for Swift Testing. Run these commands from the
repository root. They use simulated responses and require no camera.

```sh
scripts/test.sh
swift run TriggerSelfCheck
scripts/test.sh -c release
swift run -c release TriggerSelfCheck
swift run --package-path Examples/Consumer Example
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
