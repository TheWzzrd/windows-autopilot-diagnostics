# Sample output (synthetic)

`example-run/` shows what one run of the collector produces. **Everything in it is made up.**

- The device, domain, user, serial, GUIDs and IP addresses are fictional. IP addresses come from the documentation ranges (192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24), and names use `corp.example.com`.
- Event IDs and messages are illustrative. They show the file format, not real log text from any device.
- The scenario matches the case study: the device joined the domain, the network checks passed, and the Intune Management Extension never installed.

The run was not redacted, so you can see the raw format. With `-Redact`, values such as `DESKTOP-EXAMPLE01` and `192.0.2.20` would appear as tokens like `[TERM-1]` and `[IPV4-1]`.
