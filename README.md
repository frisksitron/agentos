# agentos

**A disposable Linux computer for your coding agents.** Claude Code, Codex, and Antigravity come preinstalled alongside a real desktop they can see and click (`GNOME` + isolated `agent-screen` spaces), Docker, a sandboxed browser, Homebrew, `herdr-core` (`hc`), and every common dev tool. Built as an immutable Fedora Silverblue 45 `bootc` container image (`amd64` + `arm64`), so upgrades are atomic and you can roll them back in seconds.

## Get started

Open Claude Code, Codex, or Antigravity anywhere (even an empty folder on Windows, macOS, or Linux) and paste:

> Download https://raw.githubusercontent.com/frisksitron/agentos/main/PLAYBOOK.md with curl, read all of it, and set up an agentos VM for me.

Your agent inspects your computer, shows one short plan, boots a stock Ubuntu VM on your cloud or hypervisor, converts it in place with one `podman run` (`bootc install to-existing-root --generic-image`), joins Tailscale, registers it in `hc`, verifies it, and walks you through logins.

## Repo layout

| I want to change... | Go to |
|---|---|
| First boot, disk, `/tmp`, watchdog, SSH, firewall, Docker | `system/` |
| Intel SR-IOV virtual GPU | `gpu/` |
| GNOME autologin, keyring, `agent-screen` | `desktop/` |
| Pinned CLIs (`mise`), Homebrew, `PATH` | `tools/` |
| What agents are told inside the VM | `agents/` |
| Local & CI KVM boot / upgrade / rollback test | `test/` |
| How the OS is assembled | [Containerfile](Containerfile) |
| Agent onboarding instructions | [PLAYBOOK.md](PLAYBOOK.md) |

Each folder has a matching section in [Containerfile](Containerfile) showing exactly where every file lands on the OS.

## Using your VM

Your local agents dispatch work to `<vm>` automatically over `hc` (`herdr-core`) — just ask them to run a task on `<vm>` (or open it in Herdr). When you want to hop in yourself:

```sh
ssh <vm>                                      # open a shell on the VM
ssh <vm> 'sudo bootc upgrade && sudo reboot'  # atomic OS + tools upgrade
ssh <vm> 'sudo bootc rollback && sudo reboot' # rollback /usr (git is undo for ~/)
ssh -L 5920:127.0.0.1:5920 <vm>               # watch agent-screen at vnc://localhost:5920
```

## Developing & testing

```sh
sudo podman build --network=host -t localhost/agentos .            # build and bootc-lint locally
test/boot.sh localhost/agentos                                     # boot in KVM and run all checks
cd tools && mise lock --bump --platform linux-x64,linux-arm64      # refresh pinned tool versions
```
