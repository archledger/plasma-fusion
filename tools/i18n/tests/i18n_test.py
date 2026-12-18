#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offline checks and round-trip tests for Plasma Fusion's i18n pipeline.

Covers:
  - Live repo string extraction invariants (`extract.py --check`) and byte-identical templates
  - Failure-mode checks on synthetic fixtures (plural collisions, non-literal calls, unknown domain)
  - Gettext `.po` -> `msgfmt` -> `.mo` round-trip translation lookup
  - SDDM `.ts` -> `packages/sddm-theme/build.sh` -> `.qm` -> `QTranslator` round-trip
  - Qt 6 locale-aware date/time formatting in notification and clock QML under `de_DE.UTF-8`
"""

import gettext
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

REPO = pathlib.Path(__file__).resolve().parent.parent.parent.parent
EXTRACT = REPO / "tools/i18n/extract.py"

sys.dont_write_bytecode = True
if str(EXTRACT.parent) not in sys.path:
    sys.path.insert(0, str(EXTRACT.parent))
import extract  # noqa: E402

checks = 0
failures = 0


def check(ok: bool, msg: str, detail: str = "") -> None:
    global checks, failures
    checks += 1
    if not ok:
        failures += 1
    suffix = f" - {detail}" if detail and not ok else ""
    print(("PASS " if ok else "FAIL ") + msg + suffix)


def test_repo_extraction() -> None:
    res = subprocess.run(
        [sys.executable, str(EXTRACT), "--repo", str(REPO), "--check"],
        capture_output=True,
        text=True,
        timeout=30,
    )
    check(res.returncode == 0, "extract.py --check passes on the live repo", (res.stderr or res.stdout).strip())

    with tempfile.TemporaryDirectory(prefix="pf-i18n-out-") as tmp:
        out1 = pathlib.Path(tmp) / "run1"
        out2 = pathlib.Path(tmp) / "run2"
        r1 = subprocess.run([sys.executable, str(EXTRACT), "--repo", str(REPO), "--out", str(out1)],
                            capture_output=True, text=True, timeout=30)
        r2 = subprocess.run([sys.executable, str(EXTRACT), "--repo", str(REPO), "--out", str(out2)],
                            capture_output=True, text=True, timeout=30)
        check(r1.returncode == 0 and r2.returncode == 0, "extract.py --out succeeds twice")

        expected_files = sorted([f"{d}.pot" for d in extract.PLASMA_FUSION_DOMAINS] + ["sddm-plasmafusion.ts"])
        got1 = sorted(p.name for p in out1.iterdir())
        got2 = sorted(p.name for p in out2.iterdir())
        check(got1 == expected_files and got2 == expected_files,
              f"extract.py emits all {len(extract.PLASMA_FUSION_DOMAINS)} domain .pot files plus sddm-plasmafusion.ts",
              f"missing={sorted(set(expected_files) - set(got1))} extra={sorted(set(got1) - set(expected_files))}")

        same_bytes = all((out1 / name).read_bytes() == (out2 / name).read_bytes() for name in expected_files)
        check(same_bytes, "two template runs are byte-identical")

        fusion_pot = (out1 / "plasmafusion.pot").read_text(encoding="utf-8")
        check('msgctxt "@action"\nmsgid "Focus notification banner"' in fusion_pot,
              "Focus notification banner is extracted into plasmafusion.pot")
        check("Spectacle is Recording" not in fusion_pot and "Sharing contents to %1" not in fusion_pot,
              "KDE D-Bus matching patterns do not leak into plasmafusion.pot")

        lock_pot = (out1 / "plasma_shell_org.plasmafusion.lockshell.pot").read_text(encoding="utf-8")
        check('msgid "Battery at %1%"' in lock_pot and 'msgid "%1%"' in lock_pot,
              "lockshell battery strings are extracted into Plasma Fusion lockshell catalog")

        qs_pot = (out1 / "plasma_applet_org.plasmafusion.quicksettings.pot").read_text(encoding="utf-8")
        check('msgctxt "@info remaining time, minutes"\nmsgid "%1 min"\nmsgid_plural "%1 min"' in qs_pot,
              "quicksettings '%1 min' entries unify onto a single plural template entry")

        bare_kwin_calls: list[str] = []
        for sub in ("scripts", "switcher"):
            for src_path in sorted((REPO / "packages/kwin" / sub).rglob("*")):
                if src_path.suffix not in (".qml", ".js", ".mjs"):
                    continue
                src_text = src_path.read_text(encoding="utf-8")
                src_mask = extract.code_mask(src_text, is_js=True)
                for m in re.finditer(r"(?<![\w.])k?x?i18nc?p?\s*\(", src_text):
                    if src_mask[m.start()]:
                        bare_kwin_calls.append(f"{src_path.relative_to(REPO)}:{src_text.count(chr(10), 0, m.start()) + 1}")
        check(not bare_kwin_calls,
              "KWin scripts and switcher pass explicit domain via i18nd* instead of bare i18n*",
              ", ".join(bare_kwin_calls))


def test_extractor_failure_modes() -> None:
    def make_min_repo(root: pathlib.Path, extra_qsettings_snippet: str) -> None:
        for dom in extract.PLASMA_FUSION_DOMAINS:
            if dom.startswith("plasma_applet_"):
                rel = f"packages/plasmoids/{dom[len('plasma_applet_'):]}/contents/ui/main.qml"
                call = 'i18n("Seed")'
            elif dom.startswith("plasma_shell_"):
                rel = f"packages/lockscreen/{dom[len('plasma_shell_'):]}/contents/lockscreen/Main.qml"
                call = 'i18n("Seed")'
            elif dom == "kcm_plasmafusion":
                rel = "packages/kcm-cpp/src/ui/main.qml"
                call = 'i18n("Seed")'
            elif dom == "plasma_fusion_navigation":
                rel = "packages/navigation-cpp/src/nav.cpp"
                call = 'i18n("Seed")'
            elif dom == "plasma-fusion-quicklook":
                rel = "packages/quicklook-cpp/src/main.cpp"
                call = 'i18n("Seed")'
            elif dom == "plasma-fusion-copytext-overlay":
                rel = "packages/copytext-cpp/src/main.cpp"
                call = 'i18n("Seed")'
            elif dom == "plasmafusion":
                rel = "packages/common/Sample.qml"
                call = 'i18nd("plasmafusion", "Seed")'
            else:
                continue
            p = root / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(f"Text {{ text: {call} }}\n", encoding="utf-8")

        qs = root / "packages/plasmoids/org.plasmafusion.quicksettings/contents/ui/extra.qml"
        qs.write_text(extra_qsettings_snippet, encoding="utf-8")

    with tempfile.TemporaryDirectory(prefix="pf-i18n-neg-") as tmp:
        tdir = pathlib.Path(tmp)

        r_coll = tdir / "collision"
        make_min_repo(r_coll, 'Item {\n property string a: i18nc("ctx", "%1 min")\n property string b: i18ncp("ctx", "%1 min", "%1 min", n)\n}\n')
        res = subprocess.run([sys.executable, str(EXTRACT), "--repo", str(r_coll), "--check"], capture_output=True, text=True, timeout=30)
        check(res.returncode != 0 and "collision" in res.stderr.lower(),
              "extractor rejects singular/plural collision on the same (domain, context, msgid)")

        r_coll_rev = tdir / "collision_reverse"
        make_min_repo(
            r_coll_rev,
            'Item {\n property string b: i18ncp("ctx", "%1 min", "%1 min", n)\n property string a: i18nc("ctx", "%1 min")\n}\n',
        )
        res = subprocess.run([sys.executable, str(EXTRACT), "--repo", str(r_coll_rev), "--check"], capture_output=True, text=True, timeout=30)
        check(res.returncode != 0 and "collision" in res.stderr.lower(),
              "extractor rejects plural-then-singular collision regardless of call order")

        r_nonlit = tdir / "nonliteral"
        make_min_repo(r_nonlit, 'Item {\n property string a: i18n(dynamicVar)\n}\n')
        res = subprocess.run([sys.executable, str(EXTRACT), "--repo", str(r_nonlit), "--check"], capture_output=True, text=True, timeout=30)
        check(res.returncode != 0 and "non-literal" in res.stderr.lower(),
              "extractor rejects unexpected non-literal i18n arguments")

        r_ok = tdir / "comments_concat"
        make_min_repo(
            r_ok,
            'Item {\n'
            ' // i18n(ignoredComment)\n'
            ' /* i18nd(unknownDom, "ignoredBlock") */\n'
            ' property string c: "// i18n(ignoredString)"\n'
            ' property string d: i18n("Hello " + "World")\n'
            ' property string tpl: `Status: i18n("ignoredTpl") ${i18n("ReadyFromTemplate")}`\n'
            ' property var quoteRe: /\'/g\n'
            ' property string afterRe: i18n("ReadyAfterRegex")\n'
            ' property string commentedCall: i18n /* label */ ("ReadyCommentedCall")\n'
            ' property string surrogate: i18n("Launch \\uD83D\\uDE80")\n'
            ' property string continued: i18n("Line \\\nContinuation")\n'
            '}\n',
        )
        (r_ok / "packages/kcm-cpp/src/sep.cpp").write_text(
            'const int limit = 1\'000;\nconst auto msg = i18n("ReadyAfterDigitSep");\n',
            encoding="utf-8",
        )
        r_ok_pot = tdir / "comments_pot"
        r_ok_pot.mkdir(parents=True, exist_ok=True)
        stale_pot = r_ok_pot / "stale-domain.pot"
        stale_pot.write_text('msgid ""\nmsgstr ""\n', encoding="utf-8")
        res = subprocess.run([sys.executable, str(EXTRACT), "--repo", str(r_ok), "--check", "--out", str(r_ok_pot)],
                             capture_output=True, text=True, timeout=30)
        qs_text = (r_ok_pot / "plasma_applet_org.plasmafusion.quicksettings.pot").read_text(encoding="utf-8")
        kcm_text = (r_ok_pot / "kcm_plasmafusion.pot").read_text(encoding="utf-8")
        check(res.returncode == 0
              and 'msgid "Hello World"' in qs_text
              and 'msgid "ReadyFromTemplate"' in qs_text
              and 'msgid "ReadyAfterRegex"' in qs_text
              and 'msgid "ReadyCommentedCall"' in qs_text
              and 'msgid "Launch \U0001F680"' in qs_text
              and 'msgid "Line Continuation"' in qs_text
              and 'msgid "ReadyAfterDigitSep"' in kcm_text
              and "ignoredTpl" not in qs_text
              and "ignoredString" not in qs_text
              and not stale_pot.exists(),
              "extractor handles templates, regex/digit literals, comments, surrogates, continuations, and stale .pot")

        po_bad = r_ok / "po/xx/not_a_real_domain.po"
        po_bad.parent.mkdir(parents=True, exist_ok=True)
        po_bad.write_text('msgid ""\nmsgstr ""\n"Content-Type: text/plain; charset=UTF-8\\n"\n', encoding="utf-8")
        res = subprocess.run([sys.executable, str(EXTRACT), "--repo", str(r_ok), "--check"], capture_output=True, text=True, timeout=30)
        check(res.returncode != 0 and "unknown translation domain" in res.stderr.lower(),
              "extractor rejects po/<lang>/ catalogs for unknown domains")

        # A valid catalogue passes the check, and the check writes nothing beside the null device:
        # msgfmt --strict adds .mo to the output name, so "-o /dev/null" asked for /dev/null.mo,
        # which a user may not create (the check failed) and root silently created (it passed).
        po_bad.unlink()
        po_good = r_ok / "po/de/plasmafusion.po"
        po_good.parent.mkdir(parents=True, exist_ok=True)
        po_good.write_text(
            'msgid ""\nmsgstr ""\n'
            '"Project-Id-Version: plasma-fusion\\n"\n"PO-Revision-Date: 2026-12-09 00:00+0000\\n"\n'
            '"Last-Translator: Test <test@example.invalid>\\n"\n"Language-Team: German\\n"\n"Language: de\\n"\n'
            '"MIME-Version: 1.0\\n"\n"Content-Type: text/plain; charset=UTF-8\\n"\n'
            '"Content-Transfer-Encoding: 8bit\\n"\n"Plural-Forms: nplurals=2; plural=(n != 1);\\n"\n\n'
            'msgid "Seed"\nmsgstr "Saat"\n',
            encoding="utf-8",
        )
        beside_null = pathlib.Path(os.devnull + ".mo")

        def stamp() -> tuple | None:
            # Its identity and contents' marks: a file left by an earlier run must stay as it was.
            try:
                st = beside_null.stat()
            except FileNotFoundError:
                return None
            return (st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns)

        before = stamp()
        res = subprocess.run([sys.executable, str(EXTRACT), "--repo", str(r_ok), "--check"], capture_output=True, text=True, timeout=30)
        check(res.returncode == 0, "extractor accepts a valid po/<lang>/ catalog", res.stderr.strip())
        check(stamp() == before,
              "the catalog check neither creates nor rewrites a file beside the null device (" + str(beside_null) + ")")


def test_gettext_mo_roundtrip() -> None:
    msgfmt = shutil.which("msgfmt")
    check(msgfmt is not None, "msgfmt is available for gettext round-trip")
    if msgfmt is None:
        return

    with tempfile.TemporaryDirectory(prefix="pf-i18n-mo-") as tmp:
        po_path = pathlib.Path(tmp) / "plasmafusion.po"
        mo_path = pathlib.Path(tmp) / "plasmafusion.mo"
        po_path.write_text(
            'msgid ""\n'
            'msgstr ""\n'
            '"Project-Id-Version: plasma-fusion\\n"\n'
            '"Language: xx\\n"\n'
            '"MIME-Version: 1.0\\n"\n'
            '"Content-Type: text/plain; charset=UTF-8\\n"\n'
            '"Content-Transfer-Encoding: 8bit\\n"\n'
            '"Plural-Forms: nplurals=2; plural=(n != 1);\\n"\n\n'
            'msgctxt "@action"\n'
            'msgid "Focus notification banner"\n'
            'msgstr "XX_FOCUS_BANNER"\n\n'
            'msgid "Window switcher"\n'
            'msgstr "XX_SWITCHER"\n',
            encoding="utf-8",
        )
        res = subprocess.run([msgfmt, "--check", "--strict", "-o", str(mo_path), str(po_path)],
                             capture_output=True, text=True, timeout=30)
        check(res.returncode == 0 and mo_path.is_file(), "msgfmt --check --strict compiles synthetic .po")
        if mo_path.is_file():
            with mo_path.open("rb") as fp:
                cat = gettext.GNUTranslations(fp)
            check(cat.gettext("Window switcher") == "XX_SWITCHER"
                  and cat.pgettext("@action", "Focus notification banner") == "XX_FOCUS_BANNER",
                  "compiled .mo resolves plain and msgctxt-scoped Plasma Fusion strings")


def test_sddm_ts_roundtrip() -> None:
    lrelease = extract.find_lrelease()
    check(lrelease is not None, "Qt lrelease is available for SDDM translation builds")
    if lrelease is None:
        return

    from PySide6.QtCore import QTranslator

    with tempfile.TemporaryDirectory(prefix="pf-i18n-sddm-") as tmp:
        root = pathlib.Path(tmp)
        theme_src = root / "packages/sddm-theme"
        shutil.copytree(REPO / "packages/sddm-theme", theme_src)
        shutil.rmtree(theme_src / "translations", ignore_errors=True)
        (root / "design/previews").mkdir(parents=True)
        shutil.copy2(REPO / "design/previews/Login.webp", root / "design/previews/Login.webp")

        ts_dir = theme_src / "translations"
        ts_dir.mkdir(parents=True)
        (ts_dir / "xx.ts").write_text(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            "<!DOCTYPE TS>\n"
            '<TS version="2.1" language="xx">\n'
            "<context>\n"
            "    <name>LoginCard</name>\n"
            "    <message>\n"
            "        <source>Password</source>\n"
            "        <translation>XX_PASS</translation>\n"
            "    </message>\n"
            "</context>\n"
            "<context>\n"
            "    <name>Main</name>\n"
            "    <message>\n"
            "        <source>Login failed</source>\n"
            "        <translation>XX_FAIL</translation>\n"
            "    </message>\n"
            "</context>\n"
            "</TS>\n",
            encoding="utf-8",
        )

        out1 = root / "out1"
        out2 = root / "out2"
        r1 = subprocess.run(["bash", str(theme_src / "build.sh"), str(out1)], capture_output=True, text=True, timeout=30)
        r2 = subprocess.run(["bash", str(theme_src / "build.sh"), str(out2)], capture_output=True, text=True, timeout=30)
        qm1 = out1 / "plasmafusion/translations/xx.qm"
        qm2 = out2 / "plasmafusion/translations/xx.qm"
        check(r1.returncode == 0 and r2.returncode == 0 and qm1.is_file() and qm2.is_file(),
              "sddm-theme/build.sh compiles translations/*.ts into translations/*.qm",
              r1.stderr.strip())
        if qm1.is_file() and qm2.is_file():
            check(qm1.read_bytes() == qm2.read_bytes(), "two SDDM builds with .qm produce byte-identical .qm files")
            check((qm1.parent.stat().st_mode & 0o777) == 0o755 and (qm1.stat().st_mode & 0o777) == 0o644,
                  "SDDM translations directory is 0755 and compiled .qm is 0644")
            tr = QTranslator()
            loaded = tr.load(str(qm1))
            check(loaded and tr.translate("LoginCard", "Password") == "XX_PASS"
                  and tr.translate("Main", "Login failed") == "XX_FAIL",
                  "QTranslator loads and resolves compiled SDDM .qm strings")


def test_qt6_locale_date_formatting() -> None:
    targets = (
        REPO / "packages/plasmoids/org.plasmafusion.quicksettings/contents/ui/NotificationCentreContent.qml",
        REPO / "packages/plasmoids/org.plasmafusion.quicksettings/contents/ui/NotificationCard.qml",
        REPO / "packages/plasmoids/org.plasmafusion.quicksettings/contents/ui/Backend.qml",
        REPO / "packages/plasmoids/org.plasmafusion.quicksettings/contents/ui/PowerPage.qml",
        REPO / "packages/plasmoids/org.plasmafusion.clockpill/contents/ui/WorldClocks.qml",
        REPO / "packages/plasmoids/org.plasmafusion.clockpill/contents/ui/CalendarView.qml",
        REPO / "packages/plasmoids/org.plasmafusion.livechips/contents/ui/InUsePanel.qml",
    )
    bad_calls: list[str] = []
    for path in targets:
        text = path.read_text(encoding="utf-8")
        if re.search(r"\bQt\.format(?:Date|Time)\s*\(", text) or "Qt.locale().toString(" not in text:
            bad_calls.append(str(path.relative_to(REPO)))
    check(not bad_calls, "Plasma Fusion locale-formatted date/time QML files use Qt.locale().toString() instead of Qt.formatDate/formatTime",
          ", ".join(bad_calls))

    script = (
        "import os\n"
        "from PySide6.QtGui import QGuiApplication\n"
        "from PySide6.QtQml import QQmlComponent, QQmlEngine\n"
        "app = QGuiApplication([])\n"
        "eng = QQmlEngine()\n"
        "comp = QQmlComponent(eng)\n"
        "comp.setData(b'''import QtQuick\n"
        "QtObject {\n"
        "    property var d: new Date(2026, 11, 7, 14, 5)\n"
        "    property string longDe: Qt.locale().toString(d, \"dddd, d. MMMM\")\n"
        "    property string shortDe: Qt.locale().toString(d, Qt.locale().dateFormat(Locale.ShortFormat))\n"
        "}\n"
        "''', '')\n"
        "obj = comp.create()\n"
        "print(obj.property('longDe') + '|' + obj.property('shortDe'))\n"
    )
    env = dict(os.environ, LC_ALL="de_DE.UTF-8", LANG="de_DE.UTF-8", QT_QPA_PLATFORM="offscreen")
    res = subprocess.run([sys.executable, "-c", script], env=env, capture_output=True, text=True, timeout=30)
    out = res.stdout.strip()
    check(res.returncode == 0 and out.startswith("Montag, 7. Dezember|"),
          "Qt.locale().toString() formats localized German weekday and month names in Qt 6",
          out or res.stderr.strip())


def main() -> int:
    test_repo_extraction()
    test_extractor_failure_modes()
    test_gettext_mo_roundtrip()
    test_sddm_ts_roundtrip()
    test_qt6_locale_date_formatting()
    print(f"i18n tests: {checks - failures}/{checks} passed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
