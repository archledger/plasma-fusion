#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Stand-in Arch overlays and disposable GnuPG keys. No network, pacman or VM needed."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


HERE = Path(__file__).resolve().parent
SERVER = "https://example.org/repo/releases/download/candidates"
DATABASE = "plasma-fusion-full-candidates.db"
FPR = "AB" * 20
OTHER = "CD" * 20
OPTIONS = """# Test mirror settings
[options]
Architecture = auto
SigLevel = Required DatabaseOptional

#[core-testing]
#Include = /etc/pacman.d/mirrorlist
  # [plasma-fusion-full-candidates]
"""
REPOSITORIES = """  [core]\t
Include = /etc/pacman.d/mirrorlist

[extra]
Server = https://mirror.example.org/$repo/os/$arch"""
SECTION = "[plasma-fusion-full-candidates]\nServer = " + SERVER + "\n\n"
TRIAL_CONFIG = OPTIONS + SECTION + REPOSITORIES

CURL = r"""#!/bin/bash
set -eu
if [[ -d $HOME/assets ]]; then
  echo "fetch ${!#}" >>"$HOME/calls"
  case ${!#} in
    "$SERVER/plasma-fusion-full-candidates.db"|"$SERVER/plasma-fusion-full-candidates.db.sig"|\
    "$SERVER/trial-key-$TARGET.asc")
      url=${!#}
      exec cat "$HOME/assets/${url##*/}" ;;
    *) exit 99 ;;
  esac
fi
[[ ${!#} == "$SERVER/trial-key-$TARGET.asc" ]]
echo "download $TARGET" >>"$HOME/calls"
echo "fixture $TARGET"
"""

GPG = r"""#!/bin/bash
set -eu
[[ $GNUPGHOME == "$HOME/"* && $GNUPGHOME != "$HOME/.gnupg" ]]
[[ " $* " == *" --show-keys "* && " $* " == *" --with-colons "* ]]
[[ $(cat "${!#}") == "fixture $TARGET" ]]
echo pub:::::::::
if [[ $FAULT == mismatch ]]; then
  echo "fpr:::::::::$OTHER:"
  echo sub:::::::::
  echo "fpr:::::::::$EXPECTED:"
else
  echo "fpr:::::::::$EXPECTED:"
  if [[ $FAULT == bundle ]]; then echo pub:::::::::; else echo sub:::::::::; fi
  echo "fpr:::::::::$OTHER:"
fi
[[ $FAULT != broken-key ]]
"""

# Like ssh, join the command arguments. Only the operations below can reach the stand-in.
VM = r"""#!/bin/bash
set -euo pipefail
[[ $1 == ssh && $2 == arch ]]
shift 2
cd "$PF_VM_HOME"
cmd=$*
echo "$cmd" >>calls
cmd=${cmd#LC_ALL=C }
rel=$(cat installed)
provider=kwin-fusion
if [[ $rel == 1 || $FAULT == stock || $FAULT == provider ]]; then provider=kwin; fi
repo=plasma-fusion-full-candidates
case "$cmd" in
  "sudo -n python3 -I - /etc/pacman.conf core $repo $SERVER")
    # Exercise the guest edit verbatim, substituting only the disposable config's path.
    python3 -I - conf core "$repo" "$SERVER" ;;
  'pacman-conf --repo-list')
    if [[ $FAULT == include-only ]]; then
      printf '%s\n' core extra
    elif [[ $FAULT == priority && $(cat conf) == "$TRIAL_CONFIG" ||
            $FAULT == reordered && $rel == "$TARGET" ]]; then
      printf '%s\n' core extra "$repo"
    else
      awk '/^[[:space:]]*\[/ && $1 != "[options]" {gsub(/[][]/, "", $1); print $1}' conf
    fi ;;
  "pacman-conf --repo=$repo Server")
    awk -v wanted="[$repo]" '/^[[:space:]]*\[/ {active = $1 == wanted}
      active && $1 == "Server" {print $3}' conf ;;
  'pacman-conf SigLevel')
    printf '%s\n' PackageRequired PackageTrustedOnly DatabaseOptional DatabaseTrustedOnly
    if [[ $FAULT == global ]]; then echo DatabaseTrustAll; fi ;;
  "pacman-conf --repo=$repo SigLevel")
    if [[ $FAULT == section ]]; then echo PackageRequired; fi
    if [[ $rel != 1 && $FAULT == changed-policy ]]; then echo DatabaseNever; fi
    if [[ $FAULT == conf-error ]]; then exit 1; fi ;;
  'sudo pacman -Sy')
    [[ ! -e trusted && $(cat conf) == "$TRIAL_CONFIG" ]] || exit 99
    touch synced
    if [[ $FAULT == early ]]; then exit 0; fi
    if [[ $FAULT == offline ]]; then echo "error: $repo.db: timed out" >&2; exit 1; fi
    signer=$EXPECTED
    if [[ $FAULT == different-signer ]]; then signer=$OTHER; fi
    echo "error: $repo: key \"$signer\" is unknown" >&2
    echo 'error: failed to synchronize all databases (invalid database (PGP signature))' >&2
    exit 1 ;;
  'sudo pacman-key --add') echo 'No targets specified' >&2; exit 1 ;;
  'sudo pacman-key --add -')
    [[ $rel != 1 || -e synced ]]
    if [[ -d assets ]]; then cmp -s - expected.asc; else [[ $(cat) == "fixture $TARGET" ]]; fi
    echo "$TARGET" >added ;;
  "sudo pacman-key --lsign-key $EXPECTED")
    [[ $(cat added) == "$TARGET" ]]
    echo "$TARGET" >trusted ;;
  'sudo pacman -Syu --noconfirm'*)
    [[ $(cat trusted) == "$TARGET" && $(cat conf) == "$TRIAL_CONFIG" ]]
    target=''
    if [[ $rel == 1 ]]; then target=' plasma-fusion-full'; fi
    [[ $cmd == "sudo pacman -Syu --noconfirm$target" ]]
    if [[ $FAULT != stale ]]; then echo "$TARGET" >installed; fi ;;
  'pacman -Qq kwin') echo "$provider" ;;
  'pacman -Q kwin'|'pacman -Q kwin-fusion')
    if [[ $cmd == 'pacman -Q kwin' && $provider == kwin ]]; then echo 'kwin 6.8.4-1'
    elif [[ $rel == 1 ]]; then exit 1
    elif [[ $FAULT == wrong-fork ]]; then echo "kwin-fusion 6.8.4.pf2-$rel"
    else echo "kwin-fusion 6.8.4.pf1-$rel"; fi ;;
  'find /var/lib/pacman/local/'*'kwin-[0-9]*'*)
    if [[ $FAULT == stock || $FAULT == local ]]; then
      echo /var/lib/pacman/local/kwin-6.8.4-1
    fi ;;
  'pacman -Qq'|'pacman -Q')
    if [[ $cmd == 'pacman -Qq' && $rel != 1 && $FAULT == empty-after ]]; then exit 0; fi
    {
      if [[ $rel == 1 ]]; then echo 'kwin 6.8.4-1'
      else
        echo "kwin-fusion 6.8.4.pf1-$rel"
        echo "plasma-fusion-full 0.9.1-$rel"
      fi
      for p in plasma-fusion plasma-fusion-{decoration,settings,navigation,quicklook,copytext,style,launcherentry}
      do
        if [[ $p == plasma-fusion-launcherentry ]]; then
          if [[ $rel == 1 && $FAULT == legacy-stock ]]; then continue; fi
          if [[ $rel != "$TARGET" && $FAULT == legacy-full ]]; then continue; fi
          if [[ $rel == "$TARGET" && $FAULT == missing-launcherentry ]]; then continue; fi
        fi
        if [[ $rel != 1 && $p == plasma-fusion-style ]]; then
          case $FAULT in
            partial-update) echo "$p 0.9.1-157"; continue ;;
            stock-pf) echo "$p 0.9.1-1"; continue ;;
            wrong-version) echo "$p 0.9.10-$rel"; continue ;;
            missing) continue ;;
          esac
        fi
        echo "$p 0.9.1-$rel"
      done
      echo 'qt6-base 6.12.1-2'
      echo 'plasma-desktop 6.8.4-1'
      echo 'libplasma 6.8.4-1'
      if [[ $rel != 1 && $FAULT == added ]]; then echo 'plasma-nm 6.8.4-1'; fi
    } | if [[ $cmd == 'pacman -Qq' ]]; then cut -d' ' -f1; else cat; fi ;;
  'pacman -Q qt6-base') echo 'qt6-base 6.12.1-2' ;;
  'pacman -Qi kwin-fusion')
    echo 'Name            : kwin-fusion'
    echo 'Depends On      : libplasma<6.8.80'
    if [[ $FAULT == qt ]]; then echo '                  qt6-base=6.12.10'
    else echo '                  qt6-base=6.12.1'; fi ;;
  'pacman -Qi plasma-fusion-full')
    echo 'Depends On      : libplasma>=6.8.0  libplasma<6.8.80'
    echo '                  plasma-desktop>=6.8.0'
    if [[ $FAULT != watched ]]; then echo '                  plasma-desktop<6.8.80'; fi
    echo 'Optional Deps   : plasma-desktop<6.8.80  plasma-nm>=6.8.80'
    echo 'Conflicts With  : plasma-desktop>=6.8.80'
    if [[ $FAULT == epoch ]]; then echo '                  bluedevil>=6.8.80'
    else echo '                  bluedevil>=1:6.8.80'; fi
    if [[ $FAULT != unheld ]]; then echo '                  plasma-nm>=6.8.80'; fi ;;
  'pacman -Sgq plasma') printf '%s\n' kwin libplasma plasma-desktop bluedevil plasma-nm ;;
  'pacman -Si '*)
    for name in ${cmd#pacman -Si }; do
      echo "Name            : $name"
      if [[ $name == bluedevil ]]; then echo 'Version         : 1:6.8.4-1'
      else echo 'Version         : 6.8.4-1'; fi
    done ;;
  'cat /usr/share/plasma-fusion/tools/device/gate/plasma-fusion-gate.sh')
    echo 'declare -A DB_PACKAGES=('
    extra=''
    if [[ $FAULT == more-watched ]]; then extra=' plasma-nm'; fi
    echo "  [pacman]=\"plasma-desktop kwin libplasma qt6-base qt6-declarative$extra\""
    echo ')'
    if [[ $FAULT == gate ]]; then echo 'DB_PACKAGES[pacman]="libplasma"'; fi ;;
  'cat /usr/share/plasma-fusion/full-profile')
    if [[ $FAULT == record ]]; then rel=${rel}0; fi
    if [[ $FAULT == duplicate ]]; then echo 'kwin=6.8.4.pf1-101'; fi
    echo "kwin=6.8.4.pf1-$rel"
    echo 'tag=v6.8.4-pf1' ;;
  'find /usr/share/libalpm '*)
    if [[ $rel == 1 || $FAULT == hook ]]; then
      echo /usr/share/libalpm/hooks/plasma-fusion-rebuild.hook
    fi
    if [[ $rel == 1 && $FAULT != no-script || $FAULT == script ]]; then
      echo /usr/share/libalpm/scripts/plasma-fusion-rebuild
    fi ;;
  'sudo -n python3 -')
    cat >"collector-$TARGET"
    case $FAULT in crash) echo 1 ;; collector) exit 1 ;; *) echo 0 ;; esac ;;
  *) echo "unexpected guest command: $cmd" >&2; exit 99 ;;
esac
"""


class ArchTrialTest(unittest.TestCase):
    def setUp(self):
        trial = HERE / "arch-repo-trial.sh"
        self.assertTrue(trial.is_file(), f"missing {trial.name}")
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name)
        lane = self.home / "tools/tests/release-vm"
        lane.mkdir(parents=True)
        self.script = shutil.copy2(trial, lane)
        shutil.copy2(HERE / "crash-count.py", lane)
        recipes = self.home / "packaging/arch/full-repo"
        recipes.mkdir(parents=True)
        shutil.copy2(HERE.parents[2] / "packaging/arch/full-repo/recipe-read.sh", recipes)
        (lane / "vm.sh").write_text(VM)
        for name, text in (("curl", CURL), ("gpg", GPG)):
            tool = self.home / name
            tool.write_text(text)
            tool.chmod(0o755)
        vm = self.home / "vms/arch"
        vm.mkdir(parents=True)
        (vm / "qemu.pid").write_text(str(os.getpid()))
        self.disk = (vm / "run.qcow2").open("w")
        self.addCleanup(self.disk.close)
        self.config = self.home / "conf"
        self.stock = OPTIONS + REPOSITORIES
        self.reset_stock()
        self.calls = self.home / "calls"
        self.calls.touch()
        self.pin = FPR

    def trial(self, fault="", mode="install", target="157", server=SERVER, repo_key=False,
              url=None, extra=()):
        fingerprint = self.pin if mode == "install" else "EF" * 20
        env = dict(HOME=str(self.home), PF_VM_HOME=str(self.home), TMPDIR=str(self.home),
                   PATH=f"{self.home}:/usr/bin:/bin", FAULT=fault, TARGET=target,
                   EXPECTED=fingerprint, OTHER=OTHER, SERVER=SERVER, TRIAL_CONFIG=TRIAL_CONFIG)
        args = ["bash", self.script]
        if repo_key:
            args.extend(["--repo-key", "arch", mode, server, target, *extra])
        else:
            if url is None:
                url = f"{SERVER}/trial-key-{target}.asc"
            args.extend(["arch", mode, server, url, fingerprint, target])
        result = subprocess.run(args, env=env, capture_output=True, text=True, timeout=15)
        self.assertFalse("PRIVATE KEY BLOCK" in result.stdout + result.stderr)
        self.assertNotIn("unexpected guest command", result.stderr)
        return result

    def passed(self, **args):
        result = self.trial(**args)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("arch-repo-trial: ok", result.stdout)
        collector = self.home / ("collector-" + args.get("target", "157"))
        self.assertEqual(collector.read_bytes(), (HERE / "crash-count.py").read_bytes())

    def rejected(self, fault, reason, **args):
        if args.get("mode", "install") == "install":
            self.reset_stock()
        result = self.trial(fault, **args)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn(reason, result.stderr)
        self.assertNotIn("arch-repo-trial: ok", result.stdout)

    def test_install_passes_on_a_system_that_behaves(self):
        self.passed()
        self.assertEqual(self.config.read_bytes(), TRIAL_CONFIG.encode())
        self.assertEqual(self.config.stat().st_mode & 0o777, 0o640)
        self.assertEqual((self.home / "installed").read_text(), "157\n")

    def gpg(self, *args):
        return subprocess.run(["gpg", "--batch", "--no-options", *args], env=self.key_env,
                              capture_output=True, check=True, timeout=15).stdout

    def repo_fixture(self):
        # Use real signatures, including one from a key available in the caller's keyring only.
        (self.home / "gpg").unlink()
        keys = self.home / ".gnupg"
        keys.mkdir(mode=0o700)
        self.key_env = dict(HOME=str(self.home), TMPDIR=str(self.home), PATH="/usr/bin:/bin",
                            GNUPGHOME=str(keys))
        self.addCleanup(subprocess.run, ["gpgconf", "--kill", "gpg-agent"], env=self.key_env,
                        check=True, timeout=10)
        for name in ("repo", "release"):
            self.gpg("--passphrase", "", "--quick-gen-key", f"{name} <{name}@example.invalid>",
                     "ed25519", "sign", "never")
        listing = self.gpg("--with-colons", "--list-keys").decode()
        self.pin, self.release = [line.split(":")[9] for line in listing.splitlines()
                                  if line.startswith("fpr:")]
        self.key = self.home / ".github/arch-repo-signing-key.asc"
        self.key.parent.mkdir()
        self.public = self.gpg("--armor", "--export", self.pin)
        self.other = self.gpg("--armor", "--export", self.release)
        self.key.write_bytes(self.public)
        (self.home / "expected.asc").write_bytes(self.public)
        (self.key.parent / "release-signing-key.asc").write_bytes(self.other)
        # The checker run on its own also compares the installer's copy of the key.
        installer = self.home / "scripts/install.sh"
        installer.parent.mkdir()
        literal = self.public.decode().removesuffix("\n")
        installer.write_text(f"ARCH_KEY_FP={self.pin}\nARCH_KEY_ASC='{literal}'\n")
        self.doc = self.home / "docs/RELEASING.md"
        self.doc.parent.mkdir()
        self.pin_line = f"Arch repository key: `{self.pin}`\n"
        self.doc.write_text(self.pin_line)
        self.db = self.home / "assets" / DATABASE
        self.db.parent.mkdir()
        self.db.write_bytes(b"candidate database for set 157\n")
        self.sig = self.db.with_suffix(".db.sig")
        self.gpg("--local-user", self.pin, "--detach-sign", self.db)
        checker = HERE.parent / "packages/arch-repo-key.sh"
        self.checker = self.home / "tools/tests/packages" / checker.name
        self.checker.parent.mkdir()
        shutil.copy2(checker, self.checker)

    def test_install_with_pinned_repo_key(self):
        self.repo_fixture()
        self.passed(repo_key=True)
        self.assertEqual(self.config.read_text(), TRIAL_CONFIG)
        self.assertEqual((self.home / "installed").read_text(), "157\n")
        calls = self.calls.read_text().splitlines()
        self.assertCountEqual([line for line in calls if line.startswith("fetch ")],
                              [f"fetch {SERVER}/{DATABASE}", f"fetch {SERVER}/{DATABASE}.sig"])
        self.assertLess(calls.index("LC_ALL=C sudo pacman -Sy"),
                        calls.index("LC_ALL=C sudo pacman-key --add -"))
        self.assertIn(f"LC_ALL=C sudo pacman-key --lsign-key {self.pin}", calls)

    def test_repo_key_keeps_the_guest_checks(self):
        self.repo_fixture()
        for fault, reason in (("priority", "first"), ("section", "SigLevel"), ("early", "-Sy")):
            with self.subTest(fault=fault):
                self.rejected(fault, reason, repo_key=True)
                self.assertNotIn("pacman-key", self.calls.read_text())
        self.rejected("stale", "pacman -Qq kwin: kwin", repo_key=True)
        self.rejected("wrong-fork", "expected kwin-fusion 6.8.4.pf1-157", repo_key=True)
        self.rejected("crash", "crash count: 1", repo_key=True)

    def test_guest_must_reject_the_verified_database_signer(self):
        self.repo_fixture()
        self.rejected("different-signer", "pacman -Sy", repo_key=True)
        self.assertNotIn("pacman-key", self.calls.read_text())

    def test_repo_key_rejects_a_wrong_or_ambiguous_pin_and_key(self):
        self.repo_fixture()
        check = [str(self.checker)]
        result = subprocess.run(check, env=self.key_env, timeout=15, check=True, capture_output=True)
        self.assertEqual(result.stdout, f"{self.pin}\n".encode())
        secret = self.gpg("--armor", "--export-secret-keys", self.pin)
        for fault, doc, key in (
            ("missing pin", "", self.public),
            ("wrong pin", f"Arch repository key: `{OTHER}`\n", self.public),
            ("duplicate pin", self.pin_line * 2, self.public),
            ("extra bad pin", self.pin_line + "Arch repository key: `bad`\n", self.public),
            ("malformed pin", self.pin_line.rstrip() + " extra\n", self.public),
            ("substitution", self.pin_line, self.other),
            ("release key", f"Arch repository key: `{self.release}`\n", self.other),
            ("bundle", self.pin_line, self.public + self.other),
            ("two primary keys", self.pin_line, self.gpg("--armor", "--export")),
            ("trailing data", self.pin_line, self.public + b"not part of the key\n"),
            ("binary", self.pin_line, self.gpg("--export", self.pin)),
            ("secret", self.pin_line, secret),
            ("mislabeled secret", self.pin_line, secret.replace(b"PRIVATE", b"PUBLIC")),
            ("appended secret", self.pin_line, self.public + secret),
        ):
            with self.subTest(fault=fault):
                self.doc.write_text(doc)
                self.key.write_bytes(key)
                result = subprocess.run(check, env=self.key_env, timeout=15, capture_output=True)
                self.assertEqual(result.returncode, 1)
                self.assertFalse(b"PRIVATE KEY BLOCK" in result.stdout + result.stderr)
                self.rejected("", "key", repo_key=True)
                self.assertEqual(self.calls.read_text(), "")

    def test_repo_key_requires_the_database_signature_before_trust(self):
        self.repo_fixture()
        signature = self.sig.read_bytes()
        self.sig.unlink()
        self.gpg("--local-user", self.release, "--detach-sign", self.db)
        self.rejected("", "signature", repo_key=True)
        self.sig.write_bytes(signature * 2)
        self.rejected("", "signature", repo_key=True)
        self.sig.unlink()
        self.gpg("--local-user", self.pin, "--textmode", "--detach-sign", self.db)
        self.rejected("", "signature", repo_key=True)
        self.sig.write_bytes(signature)
        self.db.write_bytes(b"changed after signing")
        self.rejected("", "signature", repo_key=True)
        self.sig.unlink()
        self.assertNotEqual(self.trial(repo_key=True).returncode, 0)
        self.assertNotIn("pacman-key", self.calls.read_text())
        self.assertNotIn("LC_ALL=C ", self.calls.read_text())
        self.assertEqual(self.config.read_text(), self.stock)

    def test_trial_key_modes_do_not_fall_back(self):
        self.repo_fixture()
        self.rejected("", "wrong key URL", url=f"{SERVER}/trial-key-158.asc")
        self.rejected("", "wrong key URL", url="https://example.org/other.asc")
        self.assertEqual(self.calls.read_text(), "")
        self.assertNotEqual(self.trial().returncode, 0)
        self.assertEqual(self.calls.read_text(), f"fetch {SERVER}/trial-key-157.asc\n")
        self.calls.write_text("")
        self.key.rename(self.db.parent / "trial-key-157.asc")
        self.rejected("", "key", repo_key=True)
        self.assertEqual(self.calls.read_text(), "")

    def test_repo_key_is_install_only_and_takes_no_key_arguments(self):
        self.repo_fixture()
        self.assertEqual(self.trial(repo_key=True, mode="update").returncode, 2)
        for extra in ((f"{SERVER}/trial-key-157.asc",), (FPR,), ("https://example.org/key", FPR)):
            with self.subTest(extra=extra):
                self.assertEqual(self.trial(repo_key=True, extra=extra).returncode, 2)
        self.assertEqual(self.calls.read_text(), "")

    def test_update_moves_the_installed_set_on_the_same_overlay(self):
        self.passed()
        self.passed(mode="update", target="158")
        self.assertEqual((self.home / "installed").read_text(), "158\n")
        self.assertEqual((self.home / "trusted").read_text(), "158\n")
        self.assertEqual(self.config.read_bytes(), TRIAL_CONFIG.encode())

    def test_update_rejects_a_crash_after_importing_the_new_key(self):
        # Start from a previous set so an install failure cannot mask an update failure.
        (self.home / "installed").write_text("157\n")
        self.config.write_text(TRIAL_CONFIG)
        self.rejected("crash", "crash count: 1", mode="update", target="158")
        self.assertEqual((self.home / "trusted").read_text(), "158\n")

    def test_fails_when_pacman_syncs_before_the_key_is_trusted(self):
        self.rejected("early", "-Sy")
        self.assertNotIn("pacman-key", self.calls.read_text())

    def test_a_network_failure_does_not_prove_signature_enforcement(self):
        self.rejected("offline", "-Sy")
        self.assertNotIn("pacman-key", self.calls.read_text())

    def test_fails_when_the_section_sets_siglevel(self):
        self.rejected("section", "SigLevel")

    def test_fails_on_other_defaults_or_an_unreadable_section(self):
        for fault in ("global", "conf-error"):
            with self.subTest(fault=fault):
                self.rejected(fault, "SigLevel")

    def test_the_transaction_must_leave_the_policy_intact(self):
        self.rejected("changed-policy", "SigLevel")

    def test_install_does_not_duplicate_a_later_trial_section(self):
        self.stock += "\n" + SECTION
        self.rejected("", "already configured")
        self.assertEqual(self.config.read_text(), self.stock)
        self.assertNotIn("sudo", self.calls.read_text())

    def test_install_needs_a_real_insertion_point(self):
        for fault, config in (("", OPTIONS), ("include-only", OPTIONS + "Include = /etc/repos\n")):
            with self.subTest(fault=fault):
                self.stock = config
                self.rejected(fault, "insertion point")
                self.assertEqual(self.config.read_text(), config)
                self.assertNotIn("pacman-key", self.calls.read_text())

    def test_install_checks_effective_priority_before_sync(self):
        self.rejected("priority", "first")
        self.assertNotIn("pacman -Sy", self.calls.read_text())
        self.assertNotIn("pacman-key", self.calls.read_text())

    def test_update_checks_effective_priority_before_trust(self):
        self.passed()
        self.calls.write_text("")
        self.rejected("priority", "first", mode="update", target="158")
        self.assertNotIn("pacman-key", self.calls.read_text())
        self.assertEqual((self.home / "installed").read_text(), "157\n")

    def test_both_transactions_recheck_effective_priority(self):
        self.rejected("reordered", "first")
        self.assertEqual((self.home / "installed").read_text(), "157\n")
        self.rejected("reordered", "first", mode="update", target="158")
        self.assertEqual((self.home / "installed").read_text(), "158\n")

    def test_fails_when_kwin_remains(self):
        for fault in ("stock", "provider", "local"):
            with self.subTest(fault=fault):
                self.rejected(fault, "kwin")

    def test_kwin_answering_through_kwin_fusion_is_not_a_failure(self):
        self.passed()
        self.assertIn("pacman -Qq kwin\n", self.calls.read_text())

    def test_fails_when_a_stock_plasma_fusion_remains(self):
        self.rejected("stock-pf", "plasma-fusion-style")

    def test_requires_the_exact_nine_packages(self):
        for fault, package in (("missing", "plasma-fusion-style"),
                               ("wrong-version", "plasma-fusion-style"),
                               ("wrong-fork", "kwin-fusion")):
            with self.subTest(fault=fault):
                self.rejected(fault, package)

    def test_fails_when_the_metapackage_leaves_a_watched_package_unpinned(self):
        self.rejected("watched", "plasma-desktop")

    def test_a_member_added_to_the_installed_gate_needs_both_bounds_too(self):
        self.rejected("more-watched", "plasma-nm")

    def test_fails_when_a_group_member_is_neither_bounded_nor_conflicted(self):
        self.rejected("unheld", "plasma-nm")

    def test_fails_when_an_absent_group_member_was_installed(self):
        self.rejected("added", "plasma-nm")

    def test_an_empty_snapshot_is_not_proof_of_no_new_members(self):
        self.rejected("empty-after", "snapshot")

    def test_rejects_an_ambiguous_profile(self):
        self.rejected("duplicate", "full-profile")

    def test_requires_epoch_and_qt_pins_gate_and_profile(self):
        for fault, reason in (("epoch", "bluedevil"), ("qt", "qt6-base"),
                              ("gate", "DB_PACKAGES"), ("record", "full-profile")):
            with self.subTest(fault=fault):
                self.rejected(fault, reason)

    def test_update_fails_when_the_set_did_not_move(self):
        self.passed()
        self.rejected("stale", "kwin-fusion", mode="update", target="158")

    def test_update_fails_when_only_one_split_package_stayed_behind(self):
        self.passed()
        self.rejected("partial-update", "plasma-fusion-style", mode="update", target="158")

    def test_accepts_legacy_seven_package_baseline_before_install_and_update(self):
        self.passed(fault="legacy-stock")
        self.passed(fault="legacy-full", mode="update", target="158")

    def test_fails_when_candidate_install_omits_launcherentry(self):
        self.rejected("missing-launcherentry", "plasma-fusion-launcherentry")

    def test_update_requires_a_lower_full_set_to_start_from(self):
        self.rejected("", "update", mode="update")
        self.passed()
        for target in ("157", "156"):
            with self.subTest(target=target):
                self.rejected("", "update", mode="update", target=target)

    def test_fails_when_the_downloaded_key_has_another_fingerprint(self):
        self.rejected("mismatch", f"the key at {SERVER}/trial-key-157.asc is {OTHER}, not {FPR}")
        self.assertNotIn("pacman-key", self.calls.read_text())

    def test_a_second_primary_or_a_failed_inspection_cannot_change_trust(self):
        for fault in ("bundle", "broken-key"):
            with self.subTest(fault=fault):
                self.rejected(fault, "key")
                self.assertNotIn("pacman-key", self.calls.read_text())

    def test_fails_when_the_aur_hook_remains(self):
        for fault in ("hook", "script", "no-script"):
            with self.subTest(fault=fault):
                self.rejected(fault, "plasma-fusion-rebuild")

    def test_crash_or_collector_failure_fails_the_trial(self):
        for fault, reason in (("crash", "crash count: 1"), ("collector", "crash collector failed")):
            with self.subTest(fault=fault):
                self.rejected(fault, reason)

    def test_refuses_config_injection_and_a_base_boot(self):
        self.assertNotEqual(self.trial(server=SERVER + "\nSigLevel = Never").returncode, 0)
        self.disk.close()
        self.rejected("", "overlay")
        self.assertNotIn("sudo", self.calls.read_text())

    def reset_stock(self):
        self.config.write_text(self.stock)
        self.config.chmod(0o640)
        for name in ("synced", "added", "trusted"):
            (self.home / name).unlink(missing_ok=True)
        (self.home / "installed").write_text("1\n")


if __name__ == "__main__":
    unittest.main()
