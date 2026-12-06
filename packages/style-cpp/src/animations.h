/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#pragma once

#include <QEasingCurve>
#include <QHash>
#include <QObject>
#include <QPointer>

#include <memory>

class QVariantAnimation;
class QWidget;

namespace PlasmaFusion
{

class StyleConfig;

enum class TransitionKind {
    Hover = 0,
    Focus = 1,
    Toggle = 2,
    Scrollbar = 3,
};

// Per-widget state transitions driven by cubic-Bezier (0.22, 1.0, 0.36, 1.0) and scaled by
// StyleConfig::animationFactor(). Tracks widgets safely via QPointer and QObject::destroyed.
class TransitionRegistry : public QObject
{
    Q_OBJECT

public:
    explicit TransitionRegistry(const StyleConfig *config, QObject *parent = nullptr);
    ~TransitionRegistry() override;

    static QEasingCurve standardEasing();
    static int baseDuration(TransitionKind kind);

    // Paint-time query: seeds initial value to target (0.0 or 1.0) if widget is not yet tracked;
    // when widget is already tracked and target changes, starts a cubic-Bezier transition (or
    // jumps immediately when AnimationDurationFactor == 0). Safely returns target (0/1) if widget == nullptr.
    qreal progress(QWidget *widget, TransitionKind kind, bool targetActive);

    // Explicit target transition: if widget is not yet tracked, transitions from !targetActive to
    // targetActive (or jumps to targetActive when AnimationDurationFactor == 0).
    qreal setTarget(QWidget *widget, TransitionKind kind, bool targetActive);

    // Current transition value without creating or mutating state.
    qreal currentValue(const QWidget *widget, TransitionKind kind, qreal fallback = 0.0) const;

    // Optional sibling widget (such as QFocusFrame) to update alongside widget during animation ticks.
    void setCompanion(const QWidget *widget, QWidget *companion);

    bool hasActiveAnimation(const QWidget *widget = nullptr) const;
    int trackedWidgetCount() const;

private:
    struct Channel {
        bool initialized = false;
        bool target = false;
        qreal value = 0.0;
        std::unique_ptr<QVariantAnimation> animation;
    };

    struct WidgetEntry {
        QPointer<QWidget> widget;
        QPointer<QWidget> companion;
        Channel channels[4];
    };

    qreal driveChannel(QWidget *widget, TransitionKind kind, bool targetActive, bool seedIfNew);
    WidgetEntry *ensureEntry(QWidget *widget);
    void removeWidget(const QObject *key);
    void snapAllRunningAnimations();

    const StyleConfig *m_config = nullptr;
    QHash<const QObject *, WidgetEntry *> m_entries;
};

} // namespace PlasmaFusion
