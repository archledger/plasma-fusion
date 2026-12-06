/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "animations.h"

#include "config.h"

#include <QAbstractAnimation>
#include <QPointF>
#include <QVariant>
#include <QVariantAnimation>
#include <QWidget>

#include <algorithm>
#include <cmath>

namespace PlasmaFusion
{

namespace
{
int channelIndex(TransitionKind kind)
{
    return std::clamp(int(kind), 0, 3);
}
} // namespace

TransitionRegistry::TransitionRegistry(const StyleConfig *config, QObject *parent)
    : QObject(parent)
    , m_config(config)
{
    if (m_config) {
        connect(m_config, &StyleConfig::animationFactorChanged, this, [this](qreal) {
            if (m_config && m_config->reducedMotion()) {
                snapAllRunningAnimations();
            }
        });
    }
}

TransitionRegistry::~TransitionRegistry()
{
    const auto entries = m_entries.values();
    m_entries.clear();
    for (WidgetEntry *entry : entries) {
        for (Channel &ch : entry->channels) {
            if (ch.animation) {
                ch.animation->disconnect();
                ch.animation->stop();
                ch.animation.reset();
            }
        }
        delete entry;
    }
}

QEasingCurve TransitionRegistry::standardEasing()
{
    QEasingCurve curve(QEasingCurve::BezierSpline);
    curve.addCubicBezierSegment(QPointF(0.22, 1.0), QPointF(0.36, 1.0), QPointF(1.0, 1.0));
    return curve;
}

int TransitionRegistry::baseDuration(TransitionKind kind)
{
    switch (kind) {
    case TransitionKind::Hover:
    case TransitionKind::Focus:
        return 100;
    case TransitionKind::Toggle:
    case TransitionKind::Scrollbar:
        return 150;
    }
    return 100;
}

qreal TransitionRegistry::progress(QWidget *widget, TransitionKind kind, bool targetActive)
{
    return driveChannel(widget, kind, targetActive, true);
}

qreal TransitionRegistry::setTarget(QWidget *widget, TransitionKind kind, bool targetActive)
{
    return driveChannel(widget, kind, targetActive, false);
}

qreal TransitionRegistry::currentValue(const QWidget *widget, TransitionKind kind, qreal fallback) const
{
    if (!widget) {
        return fallback;
    }
    const WidgetEntry *entry = m_entries.value(static_cast<const QObject *>(widget), nullptr);
    if (!entry) {
        return fallback;
    }
    const Channel &ch = entry->channels[channelIndex(kind)];
    return ch.initialized ? ch.value : fallback;
}

void TransitionRegistry::setCompanion(const QWidget *widget, QWidget *companion)
{
    if (!widget) {
        return;
    }
    if (companion) {
        WidgetEntry *entry = ensureEntry(const_cast<QWidget *>(widget));
        entry->companion = companion;
    } else if (WidgetEntry *entry = m_entries.value(static_cast<const QObject *>(widget), nullptr)) {
        entry->companion = nullptr;
    }
}

bool TransitionRegistry::hasActiveAnimation(const QWidget *widget) const
{
    if (widget) {
        const WidgetEntry *entry = m_entries.value(static_cast<const QObject *>(widget), nullptr);
        if (!entry) {
            return false;
        }
        for (const Channel &ch : entry->channels) {
            if (ch.animation && ch.animation->state() == QAbstractAnimation::Running) {
                return true;
            }
        }
        return false;
    }

    for (const WidgetEntry *entry : std::as_const(m_entries)) {
        for (const Channel &ch : entry->channels) {
            if (ch.animation && ch.animation->state() == QAbstractAnimation::Running) {
                return true;
            }
        }
    }
    return false;
}

int TransitionRegistry::trackedWidgetCount() const
{
    return m_entries.size();
}

qreal TransitionRegistry::driveChannel(QWidget *widget, TransitionKind kind, bool targetActive, bool seedIfNew)
{
    const qreal goal = targetActive ? 1.0 : 0.0;
    if (!widget) {
        return goal;
    }

    WidgetEntry *entry = ensureEntry(widget);
    Channel &ch = entry->channels[channelIndex(kind)];
    const int duration = m_config ? m_config->scaledDuration(baseDuration(kind)) : baseDuration(kind);

    if (!ch.initialized) {
        ch.initialized = true;
        ch.target = targetActive;
        if (seedIfNew || duration <= 0) {
            ch.value = goal;
            return ch.value;
        }
        ch.value = targetActive ? 0.0 : 1.0;
    } else {
        if (ch.target == targetActive) {
            return ch.value;
        }
        ch.target = targetActive;
    }

    if (duration <= 0 || qFuzzyCompare(ch.value, goal)) {
        if (ch.animation) {
            ch.animation->stop();
        }
        ch.value = goal;
        return ch.value;
    }

    if (!ch.animation) {
        ch.animation = std::make_unique<QVariantAnimation>();
        ch.animation->setEasingCurve(standardEasing());
        const int idx = channelIndex(kind);
        connect(ch.animation.get(), &QVariantAnimation::valueChanged, this, [entry, idx](const QVariant &val) {
            Channel &channel = entry->channels[idx];
            const qreal next = val.toReal();
            if (qFuzzyCompare(next, channel.value)) {
                return;
            }
            channel.value = next;
            if (entry->widget) {
                entry->widget->update();
            }
            if (entry->companion) {
                entry->companion->update();
            }
        });
    } else {
        ch.animation->stop();
    }

    const int scaledMs = std::max(1, qRound(duration * std::abs(goal - ch.value)));
    ch.animation->setDuration(scaledMs);
    ch.animation->setStartValue(ch.value);
    ch.animation->setEndValue(goal);
    ch.animation->start();
    return ch.value;
}

TransitionRegistry::WidgetEntry *TransitionRegistry::ensureEntry(QWidget *widget)
{
    const QObject *key = widget;
    if (WidgetEntry *existing = m_entries.value(key, nullptr)) {
        return existing;
    }

    auto *entry = new WidgetEntry;
    entry->widget = widget;
    m_entries.insert(key, entry);
    connect(widget, &QObject::destroyed, this, [this, key]() {
        removeWidget(key);
    });
    return entry;
}

void TransitionRegistry::removeWidget(const QObject *key)
{
    auto it = m_entries.find(key);
    if (it == m_entries.end()) {
        return;
    }
    WidgetEntry *entry = it.value();
    m_entries.erase(it);
    for (Channel &ch : entry->channels) {
        if (ch.animation) {
            ch.animation->disconnect();
            ch.animation->stop();
            ch.animation.reset();
        }
    }
    delete entry;
}

void TransitionRegistry::snapAllRunningAnimations()
{
    for (WidgetEntry *entry : std::as_const(m_entries)) {
        bool updated = false;
        for (Channel &ch : entry->channels) {
            if (ch.animation && ch.animation->state() == QAbstractAnimation::Running) {
                ch.animation->stop();
                ch.value = ch.target ? 1.0 : 0.0;
                updated = true;
            }
        }
        if (updated) {
            if (entry->widget) {
                entry->widget->update();
            }
            if (entry->companion) {
                entry->companion->update();
            }
        }
    }
}

} // namespace PlasmaFusion
