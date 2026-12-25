# Security Policy — Belfalas

## Supported Versions

Security fixes are released for the latest `main` branch and latest tagged release.

| Version | Supported |
|---|---|
| `1.2.x` | Yes |
| `< 1.2.0` | No (please upgrade) |

## Reporting a Vulnerability

Please **do not** disclose security vulnerabilities in public GitHub issues or pull requests.

Report vulnerabilities privately using **GitHub Private Vulnerability Reporting**:
- https://github.com/Antux912012/Belfalas/security/advisories/new

Please include:
- Affected version and package format (`.deb`, `.rpm`, Flatpak, Snap, AUR, Nix)
- Steps to reproduce and expected impact (include a minimal sanitized sample file if triggered by `.odp`/`.pptx`/`.md`/`.tex`)

## Response Timeline

- Acknowledgement: target within 7 days
- Triage & coordinated disclosure; reporters credited unless anonymity is requested.
- This project does not offer a paid bug bounty program.

## Security Model

- Portal-first Flatpak confinement (no `--filesystem=host` or `--filesystem=home`).
- Strict Snap confinement with WebKitGTK DMA-BUF safeguard enabled under `$SNAP`.
- Zero automatic telemetry or remote execution.
