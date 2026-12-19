/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

// Minimal KDecoration3 metadata stub so kcmctl-decoration can exercise
// PlasmaFusionKcm::applyDecoration with m_decorationInstalled == true in
// environments where plasma-fusion-decoration is not installed system-wide.

#include <QObject>

class FakeDecorationPlugin : public QObject
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID "org.kde.kdecoration3" FILE "fakedeco_shadow.json")
};

#include "fakedeco.moc"
