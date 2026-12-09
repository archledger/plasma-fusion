<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Plasma Fusion translations

Message catalogs follow KDE's gettext layout under `po/<lang>/<domain>.po`, plus Qt Linguist
files under `packages/sddm-theme/translations/<lang>.ts` for the SDDM login theme (`qsTr`).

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

- `sddm-plasmafusion.ts` (copy to `packages/sddm-theme/translations/<lang>.ts` with `<TS language="<lang>">`)

## Terminology

German follows KDE's German translations; the terms are in [`de/GLOSSARY.md`](de/GLOSSARY.md), by
jmber, the translator of the German catalogs.

## Contributing a translation

1. Initialize each target language catalog with `msginit -i build/pot/<domain>.pot -o po/<lang>/<domain>.po -l <lang>`
   (preserving `msgctxt`, and replacing the template's placeholder `Plural-Forms: nplurals=INTEGER; plural=EXPRESSION;`
   header with the target language's plural rule and corresponding `msgstr[N]` slots so `msgfmt --check --strict`
   accepts it), and optionally copy `sddm-plasmafusion.ts` to `packages/sddm-theme/translations/<lang>.ts`.
2. Add REUSE license headers (`GPL-2.0-or-later`, matching the source code you translate) or an
   entry under `REUSE.toml`, and sign off your commit under the DCO (`git commit -s`;
   see [`CONTRIBUTING.md`](../CONTRIBUTING.md)).
3. Validate locally with `tools/build.sh translations` (and `tools/build.sh sddm` when `.ts`
   catalogs are included).
