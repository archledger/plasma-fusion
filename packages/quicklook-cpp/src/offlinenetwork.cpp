// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

#include "offlinenetwork.h"

#include <QMetaObject>
#include <QNetworkReply>
#include <QNetworkRequest>

namespace
{
class DeniedNetworkReply : public QNetworkReply
{
public:
    DeniedNetworkReply(QNetworkAccessManager::Operation op, const QNetworkRequest &request, QObject *parent = nullptr)
        : QNetworkReply(parent)
    {
        setOperation(op);
        setRequest(request);
        setUrl(request.url());
        open(QIODevice::ReadOnly);
        setError(QNetworkReply::ContentAccessDenied, QStringLiteral("Network access is disabled in Quick Look"));
        QMetaObject::invokeMethod(
            this,
            [this]() {
                setFinished(true);
                Q_EMIT errorOccurred(QNetworkReply::ContentAccessDenied);
                Q_EMIT finished();
            },
            Qt::QueuedConnection);
    }

    void abort() override
    {
    }

protected:
    qint64 readData(char *, qint64) override
    {
        return -1;
    }
};
}

OfflineNetworkAccessManager::OfflineNetworkAccessManager(QObject *parent)
    : QNetworkAccessManager(parent)
{
}

QNetworkReply *OfflineNetworkAccessManager::createRequest(Operation op, const QNetworkRequest &request, QIODevice *)
{
    return new DeniedNetworkReply(op, request, this);
}

QNetworkAccessManager *OfflineNetworkAccessManagerFactory::create(QObject *parent)
{
    return new OfflineNetworkAccessManager(parent);
}
