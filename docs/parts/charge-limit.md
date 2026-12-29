# Battery charge limit (2026-10-01; persistence 2026-12-17)

Owner request after research D-desktop ("Add": a charge limit and a one-tap full charge in the quick
settings; want 14, ThinkPads keep the limit across reboots, ASUS and other firmware reset it on
reboot/resume, PowerDevil has no temporary override).

## Parts

| Part | Where |
|---|---|
| Helper | `packages/power/charge-limit/plasma-fusion-charge-limit` -> `/usr/libexec/plasma-fusion/` (build part `87-charge-limit`, noarch package) |
| polkit action | `org.plasmafusion.charge-limit` -> `/usr/share/polkit-1/actions/`; `allow_active=yes`, `allow_inactive=no`, `allow_any=no`, `exec.path` = the helper |
| Boot unit (static) | `packages/power/charge-limit/plasma-fusion-charge-limit.service` -> `/usr/lib/systemd/system/plasma-fusion-charge-limit.service` (no `[Install]` section; triggered on demand by udev) |
| Boot udev rule | `packages/power/charge-limit/90-plasma-fusion-charge-limit.rules` -> `/usr/lib/udev/rules.d/90-plasma-fusion-charge-limit.rules` |
| Resume hook | `packages/power/charge-limit/plasma-fusion-charge-limit-sleep` -> `/usr/lib/systemd/system-sleep/plasma-fusion-charge-limit` (`0755`); on NixOS wired via `systemd.packages`, `services.udev.packages`, and `powerManagement.resumeCommands` in `packaging/nix/module.nix` |
| State file | `/var/lib/plasma-fusion/charge-limit.conf` (single-line `END=50..99`, mode `0644`, created on demand by `set 50..99` and removed by `set 100` or `clear`) |
| Quick settings | `services/ChargeLimit.qml`, the `charge` facade in `Backend.qml`, the "Charge limit" tile and its choices in `QuickSettingsMain.qml` |

The helper path `/usr/libexec/plasma-fusion/plasma-fusion-charge-limit` is written in four places:
the action's `exec.path`, `ChargeLimit.qml`'s `helper` (with the action's path in `policy`),
`plasma-fusion-charge-limit.service`'s `ExecStart`, and `plasma-fusion-charge-limit-sleep`; they
must name the same file (`pkexec` matches the path). `packaging/install-tree.sh` substitutes the
distribution's helper directory across all four (Arch: `/usr/lib/plasma-fusion`; Fedora, Debian,
Ubuntu, KDE neon: `/usr/libexec/plasma-fusion`; NixOS: `$out/libexec/plasma-fusion`).

The value is the battery's own stop threshold (`/sys/class/power_supply/BAT*/charge_control_end_threshold`,
and `charge_control_start_threshold` where present), the same one PowerDevil's Energy Saving page
writes through its helper; that page shows what the tile sets. When the user picks a limit below
100 %, the helper also persists `END=<N>` in `/var/lib/plasma-fusion/charge-limit.conf` so laptops
whose firmware resets thresholds on reboot or suspend/resume restore the limit automatically.

## Helper

- `plasma-fusion-charge-limit get` prints `END START` of the first built-in battery (type Battery,
  scope not Device) with a stop threshold, `START` -1 without a start threshold; exit 2 when no
  battery has one; no privileges needed.
- `plasma-fusion-charge-limit set END` (`50..100`, whole percent without leading zeros, else exit
  64; not root: exit 77) writes every such battery: start = `END - 5` below 100, `0` at 100 (charge
  whenever below); lowering writes the start first and raising the stop first, so start stays below
  stop. When hardware writes succeed, `50..99` atomically persists `END=<N>\n` to
  `/var/lib/plasma-fusion/charge-limit.conf` (creating `/var/lib/plasma-fusion` mode `0755` when
  absent while keeping an existing `0700` directory mode intact, refusing symlinks on both the
  directory and file, writing via `mktemp` + `chmod 0644` + `mv -fT`). `set 100` writes `100` to
  sysfs and removes `/var/lib/plasma-fusion/charge-limit.conf` so reboots and resumes do not
  re-apply an old limit.
- `plasma-fusion-charge-limit clear` (root only, exit 77 otherwise) removes
  `/var/lib/plasma-fusion/charge-limit.conf` without modifying hardware thresholds (exit 0 when
  already absent; refuses symlinks).
- `plasma-fusion-charge-limit apply` (root only, exit 77 otherwise) restores the limit persisted in
  `/var/lib/plasma-fusion/charge-limit.conf`. It exits 0 silently when the file does not exist,
  when TLP manages charge thresholds, or when no built-in battery exposes
  `charge_control_end_threshold`. It refuses symlinks and non-regular files (directories, FIFOs)
  and never executes or `source`s the file: it checks the file size (`1..64` bytes) and validates a
  single line strictly matching `^END=([5-9][0-9])$`.

The tile runs `set` with `pkexec`. PowerDevil's own setter needs an administrator password
(`auth_admin_keep`); the Plasma Fusion action allows the user at the computer (active local session)
without one, like a phone's or a laptop vendor's battery setting, and only for this helper. A remote
or inactive session is refused. Because the helper runs as root, it pins `PATH` to
`/usr/sbin:/usr/bin:/sbin:/bin` at startup (preserving only immutable top-level `/nix/store/<drv>/bin`
and `/run/current-system/sw/bin` entries on NixOS or in Nix build environments) before invoking any
external command. `PF_CHARGE_LIMIT_ROOT` lets offline tests target a temporary tree and is
unconditionally refused (exit 77) whenever the helper runs as root.

## Reboot and resume persistence

- **Boot:** `90-plasma-fusion-charge-limit.rules` matches `ACTION=="add"`,
  `SUBSYSTEM=="power_supply"`, `ATTR{type}=="Battery"`, and
  `ATTR{charge_control_end_threshold}=="*"`, queuing
  `plasma-fusion-charge-limit.service` via `SYSTEMD_WANTS`. Because coldplug can run before a
  separate `/var` filesystem mounts, the udev rule does not check `TEST==` on `/var`; instead,
  the static unit (no `[Install]` section) orders itself `After=local-fs.target` and checks
  `ConditionPathExists=/var/lib/plasma-fusion/charge-limit.conf`, so machines without a persisted
  limit skip spawning the helper cleanly after local filesystems are mounted.
- **Hardening:** `plasma-fusion-charge-limit.service` runs `Type=oneshot` with
  `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`, `PrivateNetwork=yes`,
  `NoNewPrivileges=yes`, `ProtectKernelTunables=no` (required because `/sys/class/power_supply/BAT*`
  symlinks into `/sys/devices/`, which `ProtectKernelTunables=yes` mounts read-only even with
  `ReadWritePaths=`), `ProtectControlGroups=yes`, `ProtectKernelModules=yes`,
  `ProtectKernelLogs=yes`, `ReadWritePaths=/sys/class/power_supply`,
  `ReadOnlyPaths=/var/lib/plasma-fusion`, `RestrictAddressFamilies=none`, `LockPersonality=yes`,
  `MemoryDenyWriteExecute=yes`, `RestrictRealtime=yes`, `RestrictSUIDSGID=yes`,
  `RestrictNamespaces=yes`, `SystemCallArchitectures=native`, `SystemCallFilter=@system-service`,
  and `CapabilityBoundingSet=`.
- **Suspend / hibernate resume:** `/usr/lib/systemd/system-sleep/plasma-fusion-charge-limit` checks
  `case "${1:-}" in post)` and `[ -f /var/lib/plasma-fusion/charge-limit.conf ]`, then execs
  `plasma-fusion-charge-limit apply`. On NixOS, `packaging/nix/module.nix` registers
  `systemd.packages`, `services.udev.packages`, and `powerManagement.resumeCommands` with the same
  file guard.

## Quick settings

Tile "Charge limit" (shown where the helper and the action are installed system-wide and a battery
has a stop threshold): subtitle "Stops at N %", "Off" or "Charging to 100 % once"; a click turns the
limit on (`plasmafusionrc [Battery] ChargeLimit`, the last limit picked, 80 by default) or off; the
chevron offers Stop at 80 %, Stop at 90 %, Charge to 100 % once (while plugged in and limited), No limit,
Battery settings (Energy Saving). "Charge to 100 % once" stores `[Battery] RestoreChargeLimit` and
sets 100 (removing the persisted conf while charging to 100 %); the limit comes back when the
battery is full, at 100 %, or when the charger is unplugged (also when that happened while the shell
was not running), which calls `set` again and re-persists `charge-limit.conf`. The value is read
again whenever the sheet opens. Each change logs `quicksettings: charge limit N %` / `off`.

## TLP

TLP owns the thresholds when `tlp.service` is enabled and `/etc/tlp.conf` or `/etc/tlp.d/*.conf` sets
`START_CHARGE_THRESH_*` or `STOP_CHARGE_THRESH_*`: it writes them again at boot, on unplugging and on
resume (on ASUS machines on every resume), so a limit set from the quick settings would not stay. The
helper's `get` then prints a second line, `managed=tlp`, `set` refuses (exit 69), and `apply` exits
0 silently without overriding TLP. Because early boot and `plasma-fusion-charge-limit.service`
(`RestrictAddressFamilies=none`) have no `AF_UNIX` D-Bus socket, `tlp_service_enabled` falls back to
offline `systemctl --root=/ is-enabled --quiet tlp.service`. The tile shows TLP's limit
("TLP: stops at 85 %"), dimmed, without choices; a click changes nothing, and the tooltip names
TLP's configuration. Change the limit in TLP's configuration instead. Older shells ignore the extra
line.

## Tests

Quick Settings uses its `Exec.qml` runner for charge commands. Its `tests/exec_test.py`
changes the preferred limit in a temporary configuration and checks that repeated refreshes
read it back without accumulating command names. This test never sets a battery threshold.

Offline: `packages/power/charge-limit/tests/args_test.sh` (also run by `tools/build.d/87-charge-limit.sh`)
checks invalid `END` and extra-argument rejection (exit 64), non-root refusal (exit 77), refusal of
`PF_CHARGE_LIMIT_ROOT` as root, immunity to a poisoned caller `PATH`, `set` (`50..99` atomic
persistence, `0700` state-dir mode preservation, `100` conf removal, no-battery exit 2 without
persisting), `clear`, `apply` (missing conf no-op, multi-battery restore with and without start
threshold, TLP precedence, no-battery clean no-op, symlink/directory/FIFO/malformed/injection/
out-of-range conf refusal), and the `system-sleep` hook (`pre` no-op, `post` missing conf no-op,
`post` restore, and `post` with TLP active). `tools/build.d/87-charge-limit.sh` also checks `bash -n`,
`sh -n`, `shellcheck -x`, `xmllint`, and unit/udev/hook invariants.

The PATH tests run the helper's guard with three simulated invocation environments. They cover
a Nix store executable, a non-FHS Nix sandbox and a standard FHS system. The store case also runs
with kcov 43's trace prompt and checks the trace source and the resulting PATH. In these
`bash -c` probes, Bash has no source file at the top level. The prompt uses the simulated
invocation name (`$0`) there so tracing still works with `set -u` (#396).

Laptop (UX5406S, ASUS): `get` prints `85 -1` (an existing limit, no start threshold) and, since the
TLP check (2026-10-02; TLP 1.10.2 with STOP_CHARGE_THRESH_BAT0=85 in /etc/tlp.d/01-charge-limit.conf),
`managed=tlp`; `set` without root exits 77, `set 30` exits 64. ThinkPad (no TLP): `get` prints
`100 0` only. ThinkPad hardware: see the tablet2 DEPLOY-2 run of 2026-10-01 (the maintainer's
records).
