# Release rights review

**Release candidate 1.3.0-beta.1, build 37 · 27 December 2026**

**Publication on hold.** The source inventory is complete. MIT is the proposed license.
The publisher still needs to confirm rights to the code, artwork and any material
obtained under separate terms. No publication or grant of third-party rights is
implied by this review.

## What was checked

| Surface | Evidence and result |
| --- | --- |
| Source and history | The original app history has 11 commits under one author name. The Swift source, new files and release tree were inspected. Git authorship alone cannot establish ownership or rule out an employment agreement. |
| License text | The candidate [LICENSE](../LICENSE) uses the [OSI MIT text](https://opensource.org/license/mit) with the proposed 2026 WristTrigger contributors notice. Confirm the named holder and initial year before distribution. |
| Dependencies | [Package.swift](../Package.swift) declares no external Swift packages. The [example](../Examples/Consumer/Package.swift) uses the local product. The Xcode project references this same checkout. No third-party SDK binaries, firmware, activation software, fonts, media or camera capture archives were found in the candidate tree. |
| Bluetooth | The Swift implementation uses identifiers, command values and pairing behavior described by three public projects. All three have MIT notices. Their source trees are absent. |
| Wi-Fi | The Swift client and simulated responses use Canon CCAPI fields and example values. The code names six external projects. No identifiable copied library implementation was found, including the GPLv3 Python client. See [NOTICE.md](../NOTICE.md) for the individual sources and licenses. |
| Graphics | The shipping icon uses the shutter mark in [Brand.swift](../App/TriggerUI/Brand.swift). It consists of SwiftUI shapes. The UI requests system symbols by name. No exported SF Symbols files are bundled. Review [Apple’s symbol guidance](https://developer.apple.com/design/human-interface-guidelines/sf-symbols) before changing the icon. |
| Build and CI | The project uses Apple toolchains, a shared native Xcode scheme and an external checkout action. The app does not redistribute those tools. Personal signing overrides, build outputs and generated icons are excluded from Git. |

## Where the protocol implementation came from

Development records from 29 November to 1 December 2026 show Claude Code
consulting public source files and writing Swift code for this project. The
Bluetooth work included the three implementations in [NOTICE.md](../NOTICE.md).
The original shutter icon was drawn in SwiftUI. The Wi-Fi client and initial
test replies were written **before** the recorded R6 Mark III network tests.
Those tests later confirmed behavior on hardware. They cannot establish where
the original examples came from.

The comparison covered the retrieved excerpts, the original Swift writes and
the current [client](../Sources/TriggerKit/CanonCCAPI.swift),
[focus controls](../Sources/TriggerKit/FocusControl.swift) and
[self-checks](../Tools/TriggerSelfCheck/CCAPIChecks.swift). The upstream revisions
linked below identify the 27 December comparison. Development used unpinned
revisions. The review found no identifiable port of a third-party implementation.
A text comparison cannot rule out every adaptation.

| Reference | What was actually consulted | Result for this candidate |
| --- | --- | --- |
| [pedz/Canon-CCAPI-Project](https://github.com/pedz/Canon-CCAPI-Project/tree/2aad0a5ce8dd878b651caa33ea67f547c4b61187/results) | R5 Mark II JSON responses and notes. The original tests matched the aperture reply, color temperature example and part of an image quality object. | Replaced the matching examples with synthetic cases. The R6 Mark III independently reported the same ordered set of seven drive modes and the Kelvin range used for the controls. No reuse license was located. |
| [stefaema/CCAPI](https://github.com/stefaema/CCAPI/blob/a188dcf0f7bd5a724baac940759ca892fdbd42c1/ccapi/errors.py) | Python exception definitions and the mapping of camera messages to errors. | The Swift client keeps HTTP status and message. Focus handling compares three short messages also observed directly on the R6 Mark III. The Python hierarchy and mapping are absent. No reuse license was located. |
| `daviande/ccapi-js` | Development records preserve the mock handlers, example actions and tests. They show lists of choices on reads and a value alone on some writes. | The live repository was unavailable at review time. The recovered material does not establish a license. The Swift tests use a separate URL loading stub. No JavaScript handlers or source files ship. |
| Android CCAPI sample in `Chieri-JN/Intervelo` | A copy of `Constants.java` from sample version 1.3.0e was downloaded from GitHub. Six matching lines were displayed, including version names, a path and short messages. | No Java implementation, SDK or sample files ship. The device independently returned the relevant messages. The repository's authority to redistribute the sample is unknown. Do not copy or republish the sample. |
| Other public clients | The review also found Swift models and network code from `DeveloperAcademy-POSTECH/2025-C6-A6-Bracket`, ArgusCapture endpoint notes, and C++ and Python client excerpts. | No matching implementation was identified in the candidate. Keep third-party materials outside the distribution. |

The historical camera replies corroborate the exact strings `Mode not supported`,
`Live view not started` and `Device busy` used for focus and live view recovery.
The API root check only needs a successful response and uses an empty JSON object.
The self-checks exercise the parser with synthetic inputs. They require no camera.

The distinction is between implementing observed behavior and reusing someone
else's code, text or collected data. See [GitHub's licensing guidance](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/licensing-a-repository)
and the [EU court's explanation of software functionality and expression](https://curia.europa.eu/site/upload/docs/application/pdf/2012-05/cp120053en.pdf).
Public access alone supplies no general permission to relicense another work.

## Canon terms

Canon Europe's [camera overview](https://developers.canon-europe.com/s/camera)
and [FAQ](https://developers.canon-europe.com/s/article/camera-faq) describe
direct HTTP communication over CCAPI without a Canon library. This matches the
Swift implementation. The [R6 Mark III manual](https://cam.start.canon/en/C022/manual/html/UG-07_Network_0080.html)
describes the camera's public setup procedure.

The [developer terms](https://developers.canon-europe.com/developers/s/Terms%20and%20Conditions%20-%20Developers)
dated October 2018 provide for additional licenses, restrict copying of Canon
materials and impose confidentiality subject to exceptions. Those include
information made public without the recipient's fault or supplied by a source
with no duty of confidentiality to Canon. Sections 1, 2, 4, 9 and 15 are relevant.
The [camera license notice](https://developers.canon-europe.com/s/article/licence-agreement-camera-general)
says the separate license is available after access is granted. Its exact terms
and any agreement accepted by a contributor remain unverified.

The records show a separate [Canon firmware download](https://asia.canon/en/support/0401201902)
for the R6 Mark III and its download disclaimer. These terms concern the
firmware package. Keep the firmware, instructions and all vendor downloads out
of the distribution. The reviewed records contain setup research, but no
confirmed CCAPI developer portal download, acceptance of a camera developer
license or execution of the activation tool. The records cannot establish
what happened elsewhere.

## Before distribution

1. Confirm authority to license the original code, documentation and artwork
   under MIT. The proposed public notice names WristTrigger contributors and
   uses 2026, the year development began.
2. Resolve any separate agreements that actually apply. If additional nonpublic
   sources or copied material come to light, check the relevant permission or
   replace the affected parts before distributing them. Keep agreements, raw
   captures and development transcripts private.
3. Publish only a reviewed source snapshot after explicit approval. The previous
   private repository contains the superseded examples. Keep that history
   separate from this repository.
   Recheck the public snapshot and run the [release checks](Release.md).

This technical inventory does not certify ownership or determine which
agreement applies.
