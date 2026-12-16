<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Plasma Fusion translations

Message catalogs follow KDE's gettext layout under `po/<lang>/<domain>.po`, plus Qt Linguist files
under `packages/sddm-theme/translations/<lang>.ts` for the SDDM login theme (`qsTr`). For domain
details and upstream KDE domains kept intentionally, see
[`docs/parts/i18n.md`](../docs/parts/i18n.md).

## Prerequisites

- **`gettext`** (`xgettext`, `msginit`, `msgmerge`, `msgfmt`) — extract, update, and compile `.po`
  catalogs.
- **`qt6-linguist` / `qt6-l10n-tools` / `qt6-tools`** (`lrelease`, `lrelease-qt6`, or `lrelease6`)
  — compile SDDM `.ts` catalogs into `.qm`.
- **`python3`** — run `tools/i18n/extract.py` and the offline i18n unit tests.
- **`reuse`** (`uvx reuse==6.2.0 lint` or `podman run --rm -v "$PWD":/data:ro docker.io/fsfe/reuse:latest lint`)
  — check SPDX license headers on new files.

## Generating templates

```bash
python3 tools/i18n/extract.py --out build/pot
python3 tools/i18n/extract.py --check
```

`extract.py` generates one deterministic `.pot` file per Plasma Fusion translation domain:

- Plasmoids: `plasma_applet_org.plasmafusion.<name>` (`appname`, `calendarcard`, `clockpill`,
  `desktop`, `dock`, `launcher`, `livechips`, `meters`, `pen`, `quicksettings`, `systemcard`,
  `weathercard`)
- Lock screen shell: `plasma_shell_org.plasmafusion.lockshell`
- Compiled modules: `kcm_plasmafusion`, `plasma_fusion_navigation`, `plasma-fusion-quicklook`,
  `plasma-fusion-copytext-overlay`
- Shared & KWin domain: `plasmafusion`

And one Qt Linguist template for SDDM:

- `sddm-plasmafusion.ts` (copy to `packages/sddm-theme/translations/<lang>.ts` with
  `<TS version="2.1" language="<locale>">`; use the full locale tag such as `language="de_DE"` as
  in `packages/sddm-theme/translations/de.ts`, matching the Qt Linguist filename `<lang>.ts`)

## Terminology

German follows KDE's German translations; the terms are in [`de/GLOSSARY.md`](de/GLOSSARY.md), by
jmber, the translator of the German catalogs.

## Starting a new language

1. Generate fresh templates (`python3 tools/i18n/extract.py --out build/pot`).
2. Initialize each target language catalog with:
   ```bash
   mkdir -p po/<lang>
   msginit -i build/pot/<domain>.pot -o po/<lang>/<domain>.po -l <lang> --no-translator
   ```
   Preserve `msgctxt` and make sure the `Plural-Forms:` header matches the target language's plural
   rule with matching `msgstr[N]` slots so `msgfmt --check --strict` accepts it.
3. Optionally copy `build/pot/sddm-plasmafusion.ts` to
   `packages/sddm-theme/translations/<lang>.ts`, setting `<TS version="2.1" language="<locale>">`
   (for example `<TS version="2.1" language="de_DE">` in `de.ts`).
4. Add REUSE SPDX headers (`GPL-2.0-or-later`, matching the source code you translate) to each new
   `.po` / `.ts` file, or add an entry under `REUSE.toml`.
5. Validate locally and sign off your commit under the DCO (`git commit -s`; see
   [`CONTRIBUTING.md`](../CONTRIBUTING.md)).

## Updating existing `.po` catalogs (`msgmerge`)

When upstream strings change, refresh your language's existing catalogs without losing completed
translations:

```bash
python3 tools/i18n/extract.py --out build/pot
for po in po/<lang>/*.po; do
  domain=$(basename "$po" .po)
  msgmerge --update --backup=none --previous "$po" "build/pot/$domain.pot"
done
```

Review any new `#, fuzzy` entries and untranslated `msgstr ""` strings, remove the `fuzzy` flag once
confirmed, and validate with `tools/build.sh translations`.

## Validating and previewing locally

1. **Compile and check every catalog:**
   ```bash
   tools/build.sh translations
   tools/build.sh sddm   # when packages/sddm-theme/translations/*.ts changed
   ```
   This compiles `.po` files into `stage/home/.local/share/locale/<lang>/LC_MESSAGES/<domain>.mo`
   with `msgfmt --check --strict` and runs `tools/i18n/tests/i18n_test.py`.
2. **Quick local preview (without replacing your system install):**
   Point `XDG_DATA_DIRS` at the staged `.local/share` directory and launch a single component with
   `LANGUAGE=<lang>`:
   ```bash
   LANGUAGE=<lang> XDG_DATA_DIRS="$PWD/stage/home/.local/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}" \
     kcmshell6 kcm_plasmafusion
   ```
   For plasmoids or lock-screen changes across the full desktop, first build the full stage
   (`tools/build.sh` — `fusion-config.sh --install` requires the staged look-and-feel metadata),
   then deploy it with `tools/device/fusion-config.sh --install stage/home` and restart the shell
   (`systemctl --user restart plasma-plasmashell`).

   To preview translations in an isolated headless session without touching your desktop, pre-seed
   the session home from the full stage and set `PFV_LANGUAGE=<lang>`:
   ```bash
   tools/build.sh
   mkdir -p /var/tmp/pfv-i18n/home
   cp -a stage/home/. /var/tmp/pfv-i18n/home/
   PFV_LANGUAGE=<lang> tools/vsession/vsession.sh i18n <SCENARIO>
   ```
   (See [`AGENTS.md`](../AGENTS.md) for `vsession.sh` scenario options.)
