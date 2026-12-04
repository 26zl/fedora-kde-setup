# Security Policy

## Reporting a vulnerability

Use GitHub's private vulnerability reporting for this repository (Security tab, "Report a vulnerability"). Please do not open a public issue for security problems. Include the script and line, the Fedora release and what the script changed on the system.

## Scope

The scripts run commands as root through `sudo` and change the system: package repositories, kernel arguments, the GRUB menu, sysctl, udev rules, systemd units, an SELinux policy module, the firewall and a systemd sleep hook. A flaw in what they install, how they download it or how they configure the machine is in scope. Vulnerabilities in the packages themselves belong to their upstreams: Fedora, RPM Fusion, the COPR owners, Terra, NVIDIA, Flathub and the Dolphin team's Flatpak repository, the projects whose pinned GitHub or GitLab releases or commits the scripts download (lazygit, ble.sh, Nerd Fonts, ES-DE, RPCS3, shadPS4, Xenia Edge, Ollama, Strata), DuckStation, whose rolling `latest` AppImage must match the SHA-256 GitHub's release API lists for it, Chatbox, whose pinned AppImage comes from its publisher's download server, the virtio-win driver ISO `windows-vm-setup.sh` pins from fedorapeople.org, the Hugging Face model `ollama-setup.sh` pulls, and the PyPI packages `uvx` resolves for Strata's web search (`duckduckgo-mcp-server`, pinned by version and by an upload-date cutoff).

Only `main` is supported.
