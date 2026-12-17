// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

#pragma once

#include <QNetworkAccessManager>
#include <QQmlNetworkAccessManagerFactory>

// Deny-all QNetworkAccessManager for QML: every request fails immediately with
// QNetworkReply::ContentAccessDenied so rendered previews can never trigger outbound traffic.
class OfflineNetworkAccessManager : public QNetworkAccessManager
{
    Q_OBJECT

public:
    explicit OfflineNetworkAccessManager(QObject *parent = nullptr);

protected:
    QNetworkReply *createRequest(Operation op, const QNetworkRequest &request, QIODevice *outgoingData = nullptr) override;
};

class OfflineNetworkAccessManagerFactory : public QQmlNetworkAccessManagerFactory
{
public:
    QNetworkAccessManager *create(QObject *parent) override;
};
