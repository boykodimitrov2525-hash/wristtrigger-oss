# Camera compatibility

The watch app targets watchOS 10 and later. Earlier development notes record the following results. This table separates those observations from testing of **1.3.0-beta.1**, which still needs real hardware verification.

| Camera and host | Earlier observation | Beta status |
| --- | --- | --- |
| Canon EOS R6 Mark III and Apple Watch SE (first generation), watchOS 10.6.1 | Pairing, stills, AF, burst, timer, video toggle and reconnection worked on November 30, 2026 | Retest all modes, inactivity and recovery |
| Same model over camera Wi-Fi | Exposure changes for ISO, shutter speed and aperture, plus stills and AF, worked in earlier builds | Retest HTTPS, login, HTTP opt-in and setting readback |
| Canon EOS R6 Mark III and macOS Bluetooth probe | Pairing, shutter, AF, burst, timer and video worked on November 29, 2026 | Retest write acknowledgements and video confirmation |
| R6 Mark III live view on firmware 1.1.2 | Short Mac tests returned frames and accepted focus moves. Earlier sessions also saw camera errors | Experimental, disabled by default |
| Time-lapse, other Canon models, other watch sizes | No complete physical validation recorded | Reports welcome |

Prior testing used R6 Mark III firmware 1.1.x. A shared remote or API name alone does not establish support. Permissions, shooting mode, lens and firmware matter. For activation and configuration, check the [camera manual](https://cam.start.canon/en/C022/manual/html/UG-07_Network_0080.html).

## Report a camera test

We are looking for one observation at a time, especially on the **EOS R6 Mark III** with the current build and on other EOS bodies. A failed connection is useful. You can stop after the first step. Use a camera you control, away from a live shoot.

1. Note the camera model, firmware, app version or commit, host device and OS. Pick one transport. If a remote is already paired, keep it paired. Skip any step that would erase a pairing or network setting.
2. With the watch already connected over Bluetooth, check whether it reconnects after you reopen the app. For HTTPS, compare the displayed ISO with the camera. Neither check requires a shutter press.
3. Optionally, in single-shot stills mode with space on the card, frame a non-private subject. Tap once. Verify the file count on the camera. If the result is unclear, stop and inspect playback before trying anything else.
4. [Send a hardware report](https://github.com/boykodimitrov2525-hash/wristtrigger-oss/issues/new?template=compatibility.yml). Include the result observed on the camera and what the app showed. Leave untested features out. Omit serials, login details, addresses, identifiers and photos.

[Browse existing reports](https://github.com/boykodimitrov2525-hash/wristtrigger-oss/issues?q=is%3Aissue%20%22%5BCamera%5D%22%20in%3Atitle). Add a comment if the hardware, build and symptom match. For simulator or build issues use the [bug form](https://github.com/boykodimitrov2525-hash/wristtrigger-oss/issues/new?template=bug.yml). Use the [private reporting instructions](../SECURITY.md) for security issues.

### Evidence for current builds

No external hardware report has been verified for this beta yet. The table above records earlier development tests. The offline demo exercises the client with simulated replies and cannot establish compatibility.

## Before a shoot

- Check the camera display and card after a test exposure. Confirm remote control is enabled in the current camera mode.
- Record a short clip and verify start and stop on the camera. The watch records sent commands and cannot continuously verify recording state.
- Keep the watch app in the foreground. Start with a short timer or lapse and verify the actual number of frames. A missed deadline must never cause a late burst.
- For a communication error, stop sending commands, turn off live view and follow the camera's recovery instructions. A failed transfer can leave the outcome unknown.

## Mac Bluetooth probe

These commands are optional and operate a **real camera**. Pair the Mac separately from the watch. The first run may request Bluetooth permission. Do not start a hold or video test during a shoot.

```sh
scripts/probe.sh pair
scripts/probe.sh status
scripts/probe.sh focus
scripts/probe.sh shoot
scripts/probe.sh hold 2
scripts/probe.sh timer
```

The hold range is 0.1–60 seconds. For a movie test, put the camera in movie mode, enable remote control and visually confirm that recording is stopped. Only then run `scripts/probe.sh video 5 --confirm-stopped`. The duration range is 1–600 seconds. Watch the REC indicator and stop manually if necessary. A successful result indicates acknowledged control writes, not a saved clip.

To remove the Mac pairing from the probe, run `scripts/probe.sh forget`. Clear the entry on the camera separately before pairing the watch again.

## Report another camera

On GitHub, choose **Issues → New issue → Camera compatibility**. Include exact camera and firmware, watch model, watchOS version, build, connection type, what was tested and what the camera actually did. Remove network and device identifiers.
