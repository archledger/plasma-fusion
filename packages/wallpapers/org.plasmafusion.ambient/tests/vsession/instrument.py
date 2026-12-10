#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""instrument.py SRC DEST: an instrumented copy of the ambient wallpaper, for the session check.

For scenario-reduce-motion.sh (issue #275). SRC is a built package (metadata.json and contents/,
with the shared Motion.qml the build copies in); DEST must not exist: the copy is made there and
only the copy is changed, so a source tree or an installed package can never be. In the copy,
AmbientScene.qml logs, as "PFDBG <epoch ms> ...", every change of Kirigami's unit (Motion.unit),
animate, drifting, locked and covered, and once a second a heartbeat: the unit,
Kirigami.Units.longDuration itself (the value every Kirigami animation in the shell reads),
animate, drifting, the drift amount, whether the ease and the settle run. main.qml logs its
creation and each ActiveChanged it hears.
Exit status 1 for a wrong SRC or DEST; 2 when an anchor is missing: the QML changed, and the
anchors here must follow it.
"""
import shutil
import sys
from pathlib import Path

MARKER = ".pf-ambient-instrumented-copy"


def sub(text, old, new):
    if text.count(old) != 1:
        print(f"instrument.py: anchor not found once: {old!r}", file=sys.stderr)
        sys.exit(2)
    return text.replace(old, new)


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: instrument.py SRC DEST")
    src, dest = Path(sys.argv[1]), Path(sys.argv[2])
    ui = src / "contents/ui"
    if not (ui / "AmbientScene.qml").is_file() or not (ui / "main.qml").is_file():
        sys.exit(f"instrument.py: {src} is not an ambient wallpaper package")
    if dest.resolve() == src.resolve() or src.resolve() in dest.resolve().parents:
        sys.exit(f"instrument.py: {dest} is inside {src}; the copy goes outside the package")
    if dest.exists() or dest.is_symlink():
        sys.exit(f"instrument.py: {dest} exists; the copy goes to a new directory")
    dest.mkdir()
    (dest / MARKER).write_text("an instrumented copy made by instrument.py; delete it freely\n")
    # Links are followed: the copy holds regular files, so writing it can never reach the original.
    shutil.copytree(src / "contents", dest / "contents")
    if (src / "metadata.json").is_file():
        shutil.copy2(src / "metadata.json", dest / "metadata.json")

    scene_qml = dest / "contents/ui/AmbientScene.qml"
    main_qml = dest / "contents/ui/main.qml"
    scene, wallpaper = scene_qml.read_text(), main_qml.read_text()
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
    print(f"instrumented copy of {src} in {dest}")


if __name__ == "__main__":
    main()
