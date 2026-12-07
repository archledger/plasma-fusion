/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "plugin.h"
#include "style.h"

namespace PlasmaFusion
{

StylePlugin::StylePlugin(QObject *parent)
    : QStylePlugin(parent)
{
}

StylePlugin::~StylePlugin() = default;

QStyle *StylePlugin::create(const QString &key)
{
    if (key.compare(QLatin1String("PlasmaFusion"), Qt::CaseInsensitive) == 0) {
        return new Style();
    }
    return nullptr;
}

} // namespace PlasmaFusion
