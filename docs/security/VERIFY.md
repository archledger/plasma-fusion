<!-- SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com> -->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# Verifying Plasma Fusion Releases

Every Plasma Fusion release signs its git tag (`vX.Y.Z`) and its `SHA256SUMS` manifest with the
project's Ed25519 release signing key. The Arch Linux full-profile repository uses a separate
Ed25519 repository signing key.

Every command below uses an **isolated temporary `GNUPGHOME`** so your personal GPG keyring is
never modified.

## Pinned signing keys

| Key | File in repository | Primary Fingerprint | Scope |
|---|---|---|---|
| **Release signing key** (`archledger <archledger236@gmail.com>`, Ed25519, expires `2028-07-02`) | [`.github/release-signing-key.asc`](../../.github/release-signing-key.asc) | `F35053398E3C80FE20891B82C10B8492BD7F30C6` | Annotated git tags (`vX.Y.Z`), `SHA256SUMS.asc`, Launchpad PPA source uploads (`debsign`), AUR `validpgpkeys`, `install.sh` downloads |
| **Arch full-profile repository key** (`Plasma Fusion full profile, Arch repository`, Ed25519) | [`.github/arch-repo-signing-key.asc`](../../.github/arch-repo-signing-key.asc) | `1F324F69214A9DCCCDD8B33857056F29967C6E0E` | Arch `[plasma-fusion-full]` pacman database (`plasma-fusion-full.db.sig`) and full-profile packages |

## 1. Verify and inspect `install.sh` before running it

Replace `v0.11.0` with the release tag you are verifying.

```bash
set -euo pipefail
VERSION=v0.11.0
EXPECTED_FP=F35053398E3C80FE20891B82C10B8492BD7F30C6
BASE="https://github.com/archledger/plasma-fusion/releases/download/$VERSION"
RAW="https://raw.githubusercontent.com/archledger/plasma-fusion/$VERSION"

WORK=$(mktemp -d)
GPG_TMP="$WORK/gnupg"
mkdir -p -m 700 "$GPG_TMP"

curl -fsSL "$RAW/.github/release-signing-key.asc" -o "$WORK/release-signing-key.asc"
for f in install.sh SHA256SUMS SHA256SUMS.asc; do
  curl -fsSL "$BASE/$f" -o "$WORK/$f"
done

# Import into the isolated keyring without altering your shell's GNUPGHOME, then verify fingerprint.
GNUPGHOME="$GPG_TMP" gpg --batch --import "$WORK/release-signing-key.asc"
GNUPGHOME="$GPG_TMP" gpg --batch --with-colons --fingerprint \
  | awk -F: '$1=="fpr"{print $10; exit}' | grep -qx "$EXPECTED_FP"

# Verify SHA256SUMS.asc was signed by the pinned primary key.
GNUPGHOME="$GPG_TMP" gpg --batch --status-fd 1 --verify "$WORK/SHA256SUMS.asc" "$WORK/SHA256SUMS" \
  | grep -Eq "^\[GNUPG:\] VALIDSIG $EXPECTED_FP "

# Require an exact single entry for install.sh, then verify its SHA-256 digest.
(
  cd "$WORK"
  line=$(awk '$2 == "install.sh" || $2 == "*install.sh"' SHA256SUMS)
  [ "$(printf '%s\n' "$line" | grep -c .)" = 1 ]
  printf '%s\n' "$line" | sha256sum -c -
)

# Inspect the verified installer, preview the plan, then run if satisfied.
less "$WORK/install.sh"       # press q when done inspecting
sh "$WORK/install.sh" --dry-run
# sh "$WORK/install.sh"
# When finished with steps 1–2, remove the temporary directory:
# rm -rf "$WORK"
```

> **Why not `sha256sum -c --ignore-missing SHA256SUMS`?** If a filename were absent from
> `SHA256SUMS` or misspelled, `--ignore-missing` can hide the mismatch. Extracting the single
> expected line from the GPG-verified `SHA256SUMS` ensures the exact file is present and checked.

## 2. Verify release tarballs and `.deb` packages

Using the same verified `WORK` directory from step 1, verify the source tarball
(`plasma-fusion-0.11.0.tar.gz`) or the `.deb` set for Debian testing (`~testing1`), KDE neon
(`~neon1`), or the shared package (`_all.deb`):

```bash
# Example: verify the source tarball
TARGET="plasma-fusion-0.11.0.tar.gz"
curl -fsSL "$BASE/$TARGET" -o "$WORK/$TARGET"
(
  cd "$WORK"
  line=$(awk -v f="$TARGET" '$2 == f || $2 == "*" f' SHA256SUMS)
  [ "$(printf '%s\n' "$line" | grep -c .)" = 1 ]
  printf '%s\n' "$line" | sha256sum -c -
)
```

### Debian testing and KDE neon `.deb` filename rewrite on GitHub Releases

GitHub Releases rewrites any character outside `[A-Za-z0-9._-]` to `.` when assets are uploaded,
so `~testing1` and `~neon1` in `SHA256SUMS` are hosted on GitHub as `.testing1` and `.neon1`
(for example, `plasma-fusion_0.11.0-1~testing1_all.deb` downloads from
`plasma-fusion_0.11.0-1.testing1_all.deb`). Always download and install **one flavor only**
(`testing1` for Debian testing/unstable, or `neon1` for KDE neon) so the two flavors do not
collide in the same directory:

```bash
# Download and verify one .deb flavor into $WORK (set testing1 or neon1)
FLAVOR=testing1
awk -v pat="~${FLAVOR}_" '$2 ~ pat && $2 ~ /\.deb$/ { sub(/^\*/, "", $2);
  print $2 }' "$WORK/SHA256SUMS" | while IFS= read -r deb; do
  gh_deb=$(printf '%s\n' "$deb" | tr '~' '.')
  curl -fsSL "$BASE/$gh_deb" -o "$WORK/$deb"
  (
    cd "$WORK"
    line=$(awk -v f="$deb" '$2 == f || $2 == "*" f' SHA256SUMS)
    [ "$(printf '%s\n' "$line" | grep -c .)" = 1 ]
    printf '%s\n' "$line" | sha256sum -c -
  )
done

# Install that single verified flavor (use *neon1*.deb on KDE neon):
sudo apt-get install "$WORK"/plasma-fusion*testing1*.deb
plasma-fusion setup
```

If you downloaded `.deb` files manually through a browser, they arrive with `.testing1` or
`.neon1` in their filenames; rename `.testing1_` back to `~testing1_` (or `.neon1_` to
`~neon1_`) before running `sha256sum -c`, or install the single flavor directly after matching
its checksum:

```bash
# Single-flavor local install (never mix testing1 and neon1 in one glob):
sudo apt-get install ./plasma-fusion*testing1*.deb   # Debian testing/sid
sudo apt-get install ./plasma-fusion*neon1*.deb      # KDE neon
```

To verify all release files you downloaded from `SHA256SUMS` at once (after downloading the entire
set into `$WORK` under their `SHA256SUMS` names):

```bash
(cd "$WORK" && sha256sum -c SHA256SUMS)
```

## 3. Verify signed git tags and commits

From a local clone of `https://github.com/archledger/plasma-fusion.git` (run in a subshell so
`set -euo pipefail`, `GNUPGHOME`, and the cleanup trap stay isolated from your shell):

```bash
(
  set -euo pipefail
  TAG=v0.11.0
  EXPECTED_FP=F35053398E3C80FE20891B82C10B8492BD7F30C6

  gpg_tmp=$(mktemp -d)
  chmod 700 "$gpg_tmp"
  trap 'rm -rf "$gpg_tmp"' EXIT

  GNUPGHOME="$gpg_tmp" gpg --batch --import .github/release-signing-key.asc
  GNUPGHOME="$gpg_tmp" gpg --batch --with-colons --fingerprint \
    | awk -F: '$1=="fpr"{print $10; exit}' | grep -qx "$EXPECTED_FP"

  # Verify the annotated release tag signature.
  GNUPGHOME="$gpg_tmp" git tag -v "$TAG"

  # Verify a commit signature (e.g., HEAD).
  GNUPGHOME="$gpg_tmp" git verify-commit --raw HEAD
)
```

## 4. Verify the Arch `[plasma-fusion-full]` repository key

The opt-in Arch Linux full profile (`install.sh --full`) installs packages from
`https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download`. Its repository
signing key is separate from the release key and must match between both repositories byte for
byte (run in a subshell so temporary state and cleanup remain isolated):

```bash
(
  set -euo pipefail
  ARCH_FP=1F324F69214A9DCCCDD8B33857056F29967C6E0E

  work=$(mktemp -d)
  gpg_tmp="$work/gnupg"
  mkdir -p -m 700 "$gpg_tmp"
  trap 'rm -rf "$work"' EXIT

  curl -fsSL "https://raw.githubusercontent.com/archledger/plasma-fusion/v0.11.0/.github/arch-repo-signing-key.asc" \
    -o "$work/pf-key.asc"
  curl -fsSL "https://raw.githubusercontent.com/archledger/plasma-fusion-full-arch/main/keys/plasma-fusion-full-arch.asc" \
    -o "$work/repo-key.asc"
  cmp -s "$work/pf-key.asc" "$work/repo-key.asc"

  GNUPGHOME="$gpg_tmp" gpg --batch --import "$work/pf-key.asc"
  GNUPGHOME="$gpg_tmp" gpg --batch --with-colons --fingerprint \
    | awk -F: '$1=="fpr"{print $10; exit}' | grep -qx "$ARCH_FP"

  # Verify the live pacman repository database signature.
  LIVE="https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download"
  curl -fsSL "$LIVE/plasma-fusion-full.db" -o "$work/plasma-fusion-full.db"
  curl -fsSL "$LIVE/plasma-fusion-full.db.sig" -o "$work/plasma-fusion-full.db.sig"
  GNUPGHOME="$gpg_tmp" gpg --batch --status-fd 1 --verify \
    "$work/plasma-fusion-full.db.sig" "$work/plasma-fusion-full.db" \
    | grep -Eq "^\[GNUPG:\] VALIDSIG $ARCH_FP "
)
```

Before enabling `[plasma-fusion-full]`, review the trust trade-offs of placing a third-party
repository above `[core]`/`[extra]` with `pacman-key --lsign-key` in
[`../SECURITY-ASSURANCE.md#313-stock-vs-full-profile-trust-comparison-and-archledgerkwin`](../SECURITY-ASSURANCE.md#313-stock-vs-full-profile-trust-comparison-and-archledgerkwin).

## 5. Channel provenance notes

| Channel | Signature & Provenance Mechanism | Local Check |
|---|---|---|
| **Fedora Copr** (`archledger/plasma-fusion`, `archledger/plasma-fusion-full`) | Built from the release source RPM on Fedora Copr; RPMs and repo metadata are signed by Copr's per-project GPG key (`gpgcheck=1`). | `rpm -V plasma-fusion` and `rpm -qi plasma-fusion` |
| **Arch AUR** (`plasma-fusion`) | `packaging/arch/PKGBUILD` pulls `#tag=v${pkgver}?signed` and pins `validpgpkeys=('F35053398E3C80FE20891B82C10B8492BD7F30C6')`; `makepkg` verifies the tag signature before building. | Inspect `PKGBUILD` (`validpgpkeys` and `source=`) before running `makepkg` or your AUR helper |
| **Arch Full Repo** (`[plasma-fusion-full]`) | GitHub build-provenance attestations are verified before the set is signed with `1F324F69214A9DCCCDD8B33857056F29967C6E0E`; `pacman` enforces `PackageRequired` signatures. | Step 4 above + inspect `releases/latest/download/set.json` |
| **Ubuntu PPA** (`ppa:archledger/plasma-fusion`) | Source packages are signed with `debsign -k F35053398E3C80FE20891B82C10B8492BD7F30C6` before upload; Launchpad builds and signs the APT repository. | `apt-cache policy plasma-fusion` |
| **Debian testing / KDE neon `.deb`s** | Built per target and published as GitHub release assets covered by `SHA256SUMS.asc`; `install.sh` verifies `SHA256SUMS.asc` and every `.deb` digest before calling `apt-get`. | Step 2 above |
| **NixOS** (`flake.nix` / `packaging/nix/`) | Built from source via a pinned flake tag (`github:archledger/plasma-fusion/v0.11.0`, whose revision and `narHash` are locked in your consumer flake's `flake.lock`) or a non-flake `builtins.fetchGit` commit `rev`. | Step 3 on a local clone, then compare your consumer `flake.lock` `rev` (flakes) or configured `fetchGit` `rev` (non-flake) against the signed tag's commit |

## What is NOT signed

- **CI workflow artifact RPMs** uploaded by `.github/workflows/build.yml` (retained for 14 days) are
  **unsigned** and are for pull-request testing only. Do not install them in place of a signed
  release.
- **Local patch rebuilds** produced by `packaging/patches/` carry local `SHA256SUMS` only, not GPG
  signatures.
