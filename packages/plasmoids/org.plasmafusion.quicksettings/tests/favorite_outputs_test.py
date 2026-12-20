#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Run only against the isolated three-output Pulse fixture in shell-quicksettings.md."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from PySide6.QtCore import QMetaObject, QUrl
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlEngine
from PySide6.QtTest import QTest


def pulse(*args):
    return subprocess.check_output(["pactl", *args], text=True, timeout=5).strip()


def rows(group):
    return json.loads(pulse("--format=json", "list", group))


def snapshot():
    return {
        "input": pulse("get-default-source"),
        "levels": {d["name"]: (d["mute"], d["volume"]) for d in rows("sinks") + rows("sources")},
        "playback": [(s["index"], s["sink"]) for s in rows("sink-inputs")],
        "recording": [(s["index"], s["source"]) for s in rows("source-outputs")],
    }


if not os.environ.get("PULSE_SERVER") or os.environ.get("PF_AUDIO_TEST") != "1":
    raise SystemExit("Provide an explicit disposable Pulse server and PF_AUDIO_TEST=1")
outputs = {d["name"]: d["index"] for d in rows("sinks")}
if (set(outputs) != {"pf_test_speakers", "pf_test_headset", "pf_test_hdmi"}
        or pulse("get-default-sink") != "pf_test_speakers" or pulse("get-default-source") != "pf_test_input"):
    raise SystemExit("Refusing an unexpected audio configuration")
settings_home = tempfile.TemporaryDirectory(prefix="pf-favorite-outputs-")
os.environ["XDG_CONFIG_HOME"] = settings_home.name
original = snapshot()
assert original["recording"] and original["playback"][0][1] == outputs["pf_test_hdmi"]
app = QGuiApplication(sys.argv[:1])
engine = QQmlEngine()
ui = Path(__file__).resolve().parents[1] / "contents/ui"
component = QQmlComponent(engine)
component.setData(b"""
import QtQuick
import "." as Controls
import "services" as Services
Item {
    id: root
    property string announced: ""
    property bool failed: false
    property int count: audio.sinkCount
    Services.Audio { id: audio }
    Services.Exec { id: runner }
    Controls.FavoriteOutputs {
        id: favorites
        outputs: audio.sinkModel
        cardModel: audio.cardModel
        unavailablePort: audio.unavailablePort
        current: audio.sink
        execService: runner
        onConfirmed: label => root.announced = label
        onShowSound: root.failed = true
    }
    function mark() {
        for (const name of ["pf_test_speakers", "pf_test_headset"]) {
            favorites.toggle(favorites.devices().find(d => d.name === name));
        }
    }
    function cycle() { announced = ""; favorites.cycle(); }
}
""", QUrl.fromLocalFile(str(ui / "AudioFixture.qml")))
root = component.create()
assert root is not None, [e.toString() for e in component.errors()]
for _ in range(80):
    if root.property("count") == 3:
        break
    QTest.qWait(25)
assert root.property("count") == 3
QMetaObject.invokeMethod(root, "mark")
assert (Path(settings_home.name) / "plasmafusion-audio.ini").is_file()
assert pulse("get-default-sink") == "pf_test_speakers"
for name in ["pf_test_headset", "pf_test_speakers"]:
    QMetaObject.invokeMethod(root, "cycle")
    for _ in range(140):
        if root.property("announced") or root.property("failed"):
            break
        QTest.qWait(25)
    assert not root.property("failed")
    assert pulse("get-default-sink") == name
    current = next(d for d in rows("sinks") if d["name"] == name)
    assert root.property("announced") == current["description"]
    assert snapshot() == original, "routing, input, volume or mute changed"
print("Favorite outputs: two confirmed switches, explicit playback and recording routes and levels unchanged")
