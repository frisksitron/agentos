# agentos setup playbook

Set up a live **agentos** `bootc` VM registered in **`hc`** (`herdr-core`) from the user's machine (even an empty folder). Do all computer work yourself; the user only says `"go"`, clicks browser login links, and approves spend or destructive actions.

## Invariants & non-obvious traps

- **Decide, don't interrogate:** silently inspect this machine first (`hc`, `tailscale`, `ssh-add -L`/`~/.ssh/*.pub`, `gh`, `git`, local `claude`/`codex`/`agy`, hypervisor/cloud CLIs like `hcloud`, Proxmox `qm`, `virsh`, UTM, Hyper-V [elevated on Windows]), then show **one short plan** (VM name, host, specs/price, SSH public key, Tailscale, `hc`, logins) and wait for `"go"`.
- **Secrets & safety:** never put secrets in chat or command text, never touch an existing VM with user data, and **never copy `~/.codex/auth.json`** (token refresh breaks the other box).
- **Image ref:** default is `ghcr.io/frisksitron/agentos:stable` (or infer `<owner>` from the URL you fetched this playbook from if forked). Verify it is pullable before converting; if 401/403/404, stop and ask the user for the ref or auth.
- **Windows:** use **Git Bash (`export MSYS_NO_PATHCONV=1`)** or **PowerShell 7 (`pwsh`)**. PowerShell 5.1 mangles nested double quotes in `sh -c '...'` commands, writes UTF-16 with `>`, appends CRLF on pipes, and lacks `<`.
- **`hc` (`herdr-core`):** run `hc --skill` once before using `hc` and follow its current manual instead of guessing subcommands or flags.

## Flow (after `"go"`)

1. **Provision a fresh Ubuntu 26.04 (or 24.04) VM** (>= 40 GB disk, 4+ vCPU / 8+ GB RAM recommended, hostname `<vm>`).
   - **Exact `cloud-init` user-data:** ONLY `#cloud-config` and `ssh_authorized_keys: [<key>]`. Do **not** add `users:`, `runcmd`, or `packages` — another username leaves the VM without `agent` after conversion, and extra directives re-run on `agentos`. If the hypervisor has no cloud-init UI, attach an ISO labelled `cidata` holding `user-data` and `meta-data` (`instance-id: <vm>`).
   - **Pre-conversion SSH user:** log in as `ubuntu` (`root` on Hetzner). After conversion it is always `agent`. Use a separate temporary known_hosts file (`~/.ssh/known_hosts_agentos_ubuntu`) during the Ubuntu phase so its host key never races `~/.ssh/known_hosts_agentos` on reboot.
   - Verify the VM is fresh before wiping: hostname matches `<vm>`, home has only default dotfiles (`.bashrc`, `.profile`, `.bash_logout`, `.ssh`), and `/` >= 40 GB.
2. **Convert in place to `agentos`** (~5–8 min; start under `systemd-run` so a dropped SSH connection cannot kill it, then wait for the unit to exit and **never reboot before `AGENTOS_INSTALL_DONE`**):
   ```sh
   sudo systemd-run --unit=agentos-convert -- bash -ec '
     cloud-init status --wait || true
     apt-get -o DPkg::Lock::Timeout=300 update -qq
     apt-get -o DPkg::Lock::Timeout=300 install -y -qq podman
     podman run --rm --privileged --pid=host --security-opt label=type:unconfined_t \
       -v /dev:/dev -v /var/lib/containers:/var/lib/containers -v /:/target \
       ghcr.io/frisksitron/agentos:stable \
       bootc install to-existing-root --acknowledge-destructive --cleanup --skip-fetch-check --generic-image
     echo AGENTOS_INSTALL_DONE
   '
   while systemctl is-active -q agentos-convert; do sleep 5; done
   sudo journalctl -u agentos-convert --no-pager -n 40
   ```
   Confirm `AGENTOS_INSTALL_DONE` in the log (if the unit failed, stop and inspect the journal), then reboot (`sudo systemctl reboot`), delete `~/.ssh/known_hosts_agentos_ubuntu`, wait ~15–30 s, and verify `ssh <vm> 'hostname; cat /usr/share/agentos/build'` as user `agent` (configure `Host <vm>` in `~/.ssh/config` with `User agent`, `StrictHostKeyChecking accept-new`, `UserKnownHostsFile ~/.ssh/known_hosts_agentos`).
   *(If the user already booted an `agentos` disk on Tailscale, skip steps 1–2 and match the peer by full `DNSName`, never `HostName`.)*
3. **Connect Tailscale + `hc`:**
   - Join Tailscale **without `--ssh`** (SELinux enforcing skips PAM on Tailscale SSH, breaking `systemctl --user` / `agent-screen`):
     `ssh <vm> 'sudo tailscale up --operator=agent --hostname=<vm>'` — open the link for the user, then switch `HostName` in `~/.ssh/config` to the full Tailscale `DNSName` and re-verify `hostname; cat /usr/share/agentos/build`.
   - Install `hc` locally if missing (`releases.herdr.dev/core/install.sh` or `install.ps1`), run `hc --skill`, and register `<vm>` as a remote machine.
4. **Verify over `hc`:** wait for `systemctl is-system-running --wait`, check `docker info`, `hc --version`, `claude --version`, `codex --version`, `agy --version`, `cargo --version`, `brew --version`, `playwright-cli` open/close, and `agent-screen create check && agent-screen shot check /tmp/s.png && agent-screen destroy check` (plus `vulkaninfo --summary` if Intel GPU attached).
5. **Finish logins over `hc`** (only the ones in the plan; run each interactive login in a background `hc` terminal on `<vm>` and clean up temp login terminals afterward):
   - **GitHub:** `gh auth login -h github.com -p https -w` (read the device code for the user, send Enter to start polling, then run `gh auth setup-git` + `git config --global user.name/email`).
   - **Codex:** `codex login --device-auth` (fallback: `ssh -L 1455:localhost:1455 <vm> codex login`).
   - **Claude Code:** merge non-localhost `ANTHROPIC_*` proxy/API env if used locally, or start `claude` on `<vm>` for the user to attach and sign in (or deliver `claude setup-token` via file).
   - **Antigravity (`agy`):** `agy login --no-browser` → verify `agy login --status`.
6. **Prove & hand off:** run a live smoke check on each signed-in agent (`</dev/null` so Codex/SSH never hangs; allow enough timeout for model replies), remind the user to **disable Tailscale key expiry**, and tell them `<vm>` is ready for their agents via `hc` (and for them directly):
   - Shell: `ssh <vm>`
   - Upgrade: `ssh <vm> 'sudo bootc upgrade && sudo reboot'` (or ask their agent to upgrade `<vm>`)
   - Rollback (`/usr` only; git is undo for `/var/home`): `ssh <vm> 'sudo bootc rollback && sudo reboot'`
   - Watch `agent-screen`: `ssh -L 5920:127.0.0.1:5920 <vm>` → `vnc://localhost:5920`
