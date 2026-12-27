# Protocol references and acknowledgments

The proposed [MIT license](LICENSE) covers WristTrigger, TriggerKit and TriggerUI
subject to the [release rights review](Docs/LicenseReview.md). It does not grant rights to the external works linked here. The
licenses below describe those references. Check the upstream terms before reusing
their code, documentation or data.

## What ships

The Swift package has no third-party package dependencies. The example imports
the local TriggerKit product. The repository includes Swift implementations of
the camera protocols and small test responses with camera field names and values.
It does not bundle upstream clients, camera capture archives, a Canon SDK,
activation software or firmware.

[Brand.swift](App/TriggerUI/Brand.swift) defines the shutter mark used for the app
icon. The interface also requests [SF Symbols](https://developer.apple.com/sf-symbols/)
by name from Apple system frameworks. The repository includes no symbol files or
fonts. CI uses [actions/checkout](https://github.com/actions/checkout) to fetch
the repository. It is not part of the app or library.

## Bluetooth

[CanonRemoteProtocol.swift](Sources/TriggerKit/CanonRemoteProtocol.swift)
identifies the sources for the Bluetooth service and characteristic UUIDs,
button bytes and pairing sequence. Thanks to the following projects for
documenting the remote protocol and reporting camera tests.

- [gkoh/furble](https://github.com/gkoh/furble) documents remote identification
  and reconnection behavior. [MIT](https://github.com/gkoh/furble/blob/master/LICENSE),
  copyright (c) 2020 Guo-Rong Koh.
- [ids1024/cannon-bluetooth-remote](https://github.com/ids1024/cannon-bluetooth-remote)
  and the author's [protocol notes](https://iandouglasscott.com/2018/07/04/canon-dslr-bluetooth-remote-protocol/)
  describe the timer and movie mode bits. The repository uses the
  [MIT license](https://github.com/ids1024/cannon-bluetooth-remote/blob/master/LICENSE),
  copyright (C) 2018 Ian D. Scott.
- [asteppke/ESP32-Canon-BLE-Remote](https://github.com/asteppke/ESP32-Canon-BLE-Remote)
  is cited for pairing and focus observations.
  [MIT](https://github.com/asteppke/ESP32-Canon-BLE-Remote/blob/master/LICENSE.md),
  copyright (c) 2021 MacMacSTN, Arthur FINDELAIR.

## Camera Control API

[CanonCCAPI.swift](Sources/TriggerKit/CanonCCAPI.swift) links individual
requests, fields and error responses to the following sources.

- The [Canon EOS R6 Mark III manual](https://cam.start.canon/en/C022/manual/html/UG-07_Network_0080.html)
  describes network setup and authentication.
- [js051/open-eos-control](https://github.com/js051/open-eos-control/blob/main/docs/validation/eos-r6-mark-iii-android-ccapi.md)
  reports EOS R6 Mark III responses. The project uses
  [Apache 2.0](https://github.com/js051/open-eos-control/blob/main/LICENSE).
- [linkacam/canon-client](https://github.com/linkacam/canon-client) documents
  camera settings. Its [package manifest](https://github.com/linkacam/canon-client/blob/main/package.json)
  declares MIT.
- [horshack-dpreview/Canomate](https://github.com/horshack-dpreview/Canomate)
  is cited for camera busy responses and retry behavior. Its
  [GPLv3](https://github.com/horshack-dpreview/Canomate/blob/master/LICENSE)
  Python client is neither bundled nor invoked by TriggerKit.

Other protocol references are listed for attribution only. No source code or
response archives from them are distributed here.

- [pedz/Canon-CCAPI-Project](https://github.com/pedz/Canon-CCAPI-Project) describes
  EOS R5 Mark II reply formats. No license declaration was found at the repository root.
- [stefaema/CCAPI](https://github.com/stefaema/CCAPI) describes camera HTTP 503
  responses. No license declaration was found at the repository root.
- The mock handlers and tests in `daviande/ccapi-js` were consulted for settings
  formats. Development records confirmed the lookup. The live repository was
  unavailable at review time and the license could not be verified.
- Other development references included Bracket's Swift network models,
  ArgusCapture's endpoint notes, the `evoth/esp-intervalometer` and
  `laszewsk/canon-r7-ccapi` clients, and selected constants from a copy of
  Canon's Android CCAPI sample in `Chieri-JN/Intervelo`. The project claims
  no rights to those materials. See the [review](Docs/LicenseReview.md) for
  the checks against camera behavior.

Product names identify hardware and platforms. WristTrigger is independent of
Canon and Apple.
