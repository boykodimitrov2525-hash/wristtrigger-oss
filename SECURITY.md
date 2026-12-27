# Security

## Report a vulnerability

Use **Security → Advisories → Report a vulnerability** on the GitHub repository
to contact maintainers privately. If the option is missing, open an issue
requesting a private contact channel. Keep all vulnerability details out of
public issues and pull requests.

Include the affected release or commit, operating system, camera model,
firmware, connection type, expected behavior, observed impact and a minimal
reproduction using a simulated camera when possible. Remove camera identifiers,
usernames, passwords, private images, IP addresses, network names and signing
details. Only test on devices and networks you control or have permission to use.

Security fixes target the current development branch and latest release.
Treat prereleases as experimental.

## Camera connections

- Bluetooth works independently of camera Wi-Fi. Leave Wi-Fi control off if
  you only need Bluetooth.
- Use HTTPS with a trusted camera certificate and enable camera authentication
  where supported. WristTrigger uses system certificate checks. If trust fails,
  use Bluetooth while you resolve the camera's certificate configuration.
- Plain HTTP is an explicit compatibility option for an isolated local camera
  network. It provides no encryption or server authentication. Anyone with
  access to the network may see live view or issue camera commands. Never
  enter credentials in HTTP mode or use it on a shared network.
- The app keeps login credentials in memory for the session. It uses local
  preferences for settings and pairing information. Use **Forget camera**
  before handing over the watch and remove the remote on the camera itself.
- Verify recording and capture results on the camera. A command acknowledgement
  alone does not establish that the camera saved a file.

## Integrators

Review the privacy manifest and usage descriptions for your own app when
embedding TriggerKit. Include the reasons for any required-reason APIs you use,
avoid logging requests or credentials, and keep transport exceptions scoped
to the camera. Report unintended commands after device changes or cancellation
as security concerns if they could affect another user or camera.
