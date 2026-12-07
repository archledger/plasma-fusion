/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#pragma once

#include <QStylePlugin>

namespace PlasmaFusion
{

class StylePlugin : public QStylePlugin
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID "org.qt-project.Qt.QStyleFactoryInterface" FILE "plugin.json")

public:
    explicit StylePlugin(QObject *parent = nullptr);
    ~StylePlugin() override;

    QStyle *create(const QString &key) override;
};

} // namespace PlasmaFusion
