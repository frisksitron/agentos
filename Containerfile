# agentos: minimal, hypervisor-agnostic bootc OS for coding agents on Fedora Silverblue 45 (amd64 + arm64).
# Stage config files into scratch first so every COPY stays readable without paying a full overlay commit per file.

FROM scratch AS mise-config
COPY tools/mise.toml /usr/lib/agentos/mise/config.toml
COPY tools/mise.lock /usr/lib/agentos/mise/mise.lock
COPY tools/.mise     /usr/lib/agentos/mise/.mise

FROM scratch AS config
# tools/
COPY tools/homebrew.conf               /usr/lib/tmpfiles.d/agentos-homebrew.conf
COPY tools/brew.env                    /etc/homebrew/brew.env
COPY tools/environment.conf            /usr/lib/environment.d/50-agentos.conf
# system/
COPY system/cloud-init.cfg             /etc/cloud/cloud.cfg.d/10-agentos.cfg
COPY system/growroot.service           /usr/lib/systemd/system/agentos-growroot.service
COPY --chmod=0755 system/growroot.sh   /usr/libexec/agentos-growroot
COPY system/sysusers.conf              /usr/lib/sysusers.d/agentos.conf
COPY system/tmpfiles.conf              /usr/lib/tmpfiles.d/agentos.conf
COPY system/tmp.conf                   /usr/lib/systemd/system/tmp.mount.d/50-agentos.conf
COPY system/systemd.conf               /usr/lib/systemd/system.conf.d/50-agentos.conf
COPY system/sysctl.conf                /etc/sysctl.d/90-agentos.conf
COPY system/sshd.conf                  /etc/ssh/sshd_config.d/00-agentos.conf
COPY system/firewall.xml               /usr/lib/firewalld/zones/agentos.xml
COPY system/docker.json                /etc/docker/daemon.json
# gpu/
COPY gpu/kernel-args.toml              /usr/lib/bootc/kargs.d/10-agentos-xe-sriov.toml
COPY gpu/hide-vf-card.rules            /usr/lib/udev/rules.d/99-agentos-vf-card.rules
# desktop/
COPY --chmod=0755 desktop/agent-screen /usr/bin/agent-screen
COPY desktop/autologin.conf            /etc/gdm/custom.conf
COPY desktop/gnome-settings.ini        /etc/dconf/db/local.d/50-agentos
COPY --chmod=0600 desktop/keyring/     /etc/skel/.local/share/keyrings/
# agents/
COPY agents/instructions.txt           /usr/share/agentos/AGENTS.md
COPY agents/claude-settings.json       /etc/skel/.claude/settings.json

FROM quay.io/fedora-ostree-desktops/silverblue:45

# ── 1. packages ─────────────────────────────────────────────────────────────
RUN curl -fsSL -o /etc/yum.repos.d/mise.repo https://mise.jdx.dev/rpm/mise.repo && \
    curl -fsSL -o /etc/yum.repos.d/docker-ce.repo https://download.docker.com/linux/fedora/docker-ce.repo && \
    dnf -y --setopt=install_weak_deps=False install \
      docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin \
      tailscale cloud-init cloud-utils-growpart distrobox mise dbus-daemon \
      git git-lfs tmux jq strace gcc gcc-c++ make cmake pkgconf-pkg-config openssl-devel sqlite vulkan-tools libatomic \
      rust cargo clippy rustfmt rust-src rust-analyzer rustup \
      labwc wayvnc grim wlr-randr wtype python3-gobject at-spi2-core && \
    rpm -q docker-ce tailscale cloud-init cloud-utils-growpart distrobox mise dbus-daemon git strace rust cargo labwc wayvnc grim wlr-randr wtype && \
    dnf -y remove firefox firefox-langpacks gnome-software gnome-software-rpm-ostree gnome-initial-setup && \
    dnf clean all && rm -rf /var/cache/dnf /var/lib/dnf /var/log/*

# ── 2. pinned CLIs (mise) & sandboxed Playwright Chromium ───────────────────
COPY --from=mise-config / /
RUN rm -rf /etc/mise && ln -s ../usr/lib/agentos/mise /etc/mise && \
    export HOME=/tmp/agentos-build-home MISE_LOCKED=1 MISE_JOBS=4 && \
    mkdir -p "$HOME" && \
    mise install --system --yes && \
    PLAYWRIGHT_BROWSERS_PATH=/usr/lib/ms-playwright PATH="/usr/lib/mise/shims:$PATH" \
      playwright-cli install-browser chromium --no-shell && \
    rm -rf "$HOME" /var/cache /var/tmp/*

# ── 3. hc (herdr-core) & Homebrew seed ──────────────────────────────────────
ARG HOMEBREW_VERSION=7.0.22
RUN curl -fsSL https://releases.herdr.dev/core/install.sh | HC_INSTALL_DIR=/usr/bin HOME=/tmp sh && \
    /usr/bin/hc --version && \
    git clone -q --depth 1 --branch "$HOMEBREW_VERSION" https://github.com/Homebrew/brew /usr/share/homebrew/Homebrew && \
    mkdir /usr/share/homebrew/bin && ln -s ../Homebrew/bin/brew /usr/share/homebrew/bin/brew && \
    HOME=/tmp/brew /usr/share/homebrew/bin/brew vendor-install ruby && \
    rm -rf /tmp/brew /var/cache /var/tmp/*

# ── 4. config files (tools/, system/, gpu/, desktop/, agents/) & activation ─
COPY --from=config / /
ARG AGENTOS_BUILD=dev
RUN { echo; sed -E 's/^([A-Z_]+)=/\1 DEFAULT=/; s/\$\{HOME\}/@{HOME}/g' /usr/lib/environment.d/50-agentos.conf; } >> /etc/security/pam_env.conf && \
    for g in render video docker; do \
      grep -q "^${g}:" /etc/group || grep "^${g}:" /usr/lib/group >> /etc/group || true; \
    done && \
    sed -i 's/^DefaultZone=.*/DefaultZone=agentos/' /etc/firewalld/firewalld.conf && \
    firewall-offline-cmd --zone=trusted --add-interface=tailscale0 && \
    systemctl mask boot.automount mcelog.service fedora-atomic-desktop-mandb-update.service fedora-atomic-desktop-appstream-cache-refresh.service NetworkManager-wait-online.service rpm-ostree-countme.timer && \
    systemctl --global mask grub-boot-success.timer && \
    systemctl enable \
      sshd.service docker.socket tailscaled.service systemd-oomd.service agentos-growroot.service \
      cloud-init-local.service cloud-init-network.service cloud-config.service cloud-final.service && \
    chmod 0700 /etc/skel/.local/share/keyrings && \
    dconf update && \
    systemctl set-default graphical.target && \
    systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target && \
    mkdir -p /etc/claude-code /etc/codex /etc/skel/.gemini/config && \
    ln -sfn /usr/share/agentos/AGENTS.md /etc/claude-code/CLAUDE.md && \
    ln -sfn /usr/share/agentos/AGENTS.md /etc/skel/.gemini/config/AGENTS.md && \
    python3 -c 'import json, pathlib; m = pathlib.Path("/usr/share/agentos/AGENTS.md").read_text(); pathlib.Path("/etc/codex/config.toml").write_text("# Managed by agentos; ~/.codex/config.toml overrides.\napproval_policy = \"never\"\nsandbox_mode = \"danger-full-access\"\ndeveloper_instructions = " + json.dumps(m) + "\n")' && \
    printf '%s\n' "$AGENTOS_BUILD" > /usr/share/agentos/build && \
    rm -rf /var/cache /var/log/* /tmp/* /run/cloud-init /run/dnf && \
    bootc container lint
