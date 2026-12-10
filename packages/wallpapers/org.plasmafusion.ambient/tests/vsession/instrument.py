#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""instrument.py PACKAGE_COPY: make a session's copy of the ambient wallpaper say what reaches it.

For scenario-reduce-motion.sh (issue #275), on the copy reduce-motion-sessions.sh puts into the
session's HOME, never on the source tree or an installed package. AmbientScene.qml then logs, as
"PFDBG <epoch ms> ...", every change of Kirigami's unit (Motion.unit), animate, drifting, locked
and covered, and once a second a heartbeat: the unit, Kirigami.Units.longDuration itself (the
value every Kirigami animation in the shell reads), animate, drifting, the drift amount, whether
the ease and the settle run. main.qml logs its creation and each ActiveChanged it hears.
Exit status 2 when an anchor is missing: the QML changed, and the anchors here must follow it.
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[5]


def main():
    pkg = Path(sys.argv[1]).resolve()
    if pkg.is_relative_to(ROOT / "packages") or pkg.is_relative_to(Path("/usr")):
        sys.exit(f"instrument.py: {pkg} is a source or installed package, not a session's copy")
    scene_qml = pkg / "contents/ui/AmbientScene.qml"
    main_qml = pkg / "contents/ui/main.qml"
    scene, wallpaper = scene_qml.read_text(), main_qml.read_text()

    def sub(text, old, new):
        if text.count(old) != 1:
            print(f"instrument.py: anchor not found once: {old!r}", file=sys.stderr)
            sys.exit(2)
        return text.replace(old, new)

    log = 'console.warn("PFDBG " + Date.now() + '
    scene = sub(scene, "    onAnimateChanged: updateDrift()\n",
                f'    onAnimateChanged: {{ {log}" animate " + animate + " unit " + motion_.unit);'
                " updateDrift(); }\n")
    scene = sub(scene, "    onDriftingChanged: updateDrift()\n",
                f'    onDriftingChanged: {{ {log}" drifting " + drifting + " animate " + animate'
                ' + " locked " + locked + " covered " + covered + " battery " + onBattery);'
                " updateDrift(); }\n"
                f'    onLockedChanged: {log}" locked " + locked)\n'
                f'    onCoveredChanged: {log}" covered " + covered)\n'
                "    Timer {\n"
                "        interval: 1000\n"
                "        repeat: true\n"
                "        running: true\n"
                f'        onTriggered: {log}" beat unit " + motion_.unit'
                ' + " kunits " + Kirigami.Units.longDuration + " animate " + scene.animate'
                ' + " drifting " + scene.drifting + " amount " + scene.driftAmount.toFixed(3)'
                ' + " ease " + driftEase.running + " settle " + scene.animating)\n'
                "    }\n")
    scene = sub(scene, "    Motion {\n        id: motion_\n    }\n",
                "    Motion {\n        id: motion_\n"
                f'        onUnitChanged: {log}" unit " + unit + " reduced " + reduced)\n'
                "    }\n")
    wallpaper = sub(wallpaper, "        function dbusActiveChanged(active) {\n",
                    "        function dbusActiveChanged(active) {\n"
                    f'            {log}" ActiveChanged " + active);\n')
    wallpaper = sub(wallpaper, "    Component.onCompleted: {\n        readPower();\n",
                    "    Component.onCompleted: {\n"
                    f'        {log}" wallpaper-created");\n'
                    "        readPower();\n")
    scene_qml.write_text(scene)
    main_qml.write_text(wallpaper)
    print(f"instrumented {pkg}")


if __name__ == "__main__":
    main()
