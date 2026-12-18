// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// File-transfer progress on the dock's apps: the jobs of Plasma's notification server (a Dolphin
// copy, a download) by the app's desktop entry, as libnotificationmanager reports them to the stock
// task manager (JobsModelPrivate::updateApplicationPercentage: the mean of the percentages of the
// app's jobs that have not stopped). Tests: tests/jobs.test.js.
.pragma library

// The job states of NotificationManager.Notifications (JobStateStopped, JobStateRunning,
// JobStateSuspended).
const STOPPED = 0;

// jobs: [{desktopEntry, percentage, state}]. Returns {desktopEntry: {count, progress}}, progress
// 0..1 in whole percent, for every app with a job that has not stopped.
function progressByApp(jobs) {
    const sums = {};
    for (const job of jobs || []) {
        const key = String(job && job.desktopEntry || "").replace(/\.desktop$/, "");
        if (key === "" || job.state === STOPPED) {
            continue;
        }
        const percent = Math.max(0, Math.min(100, Math.round(Number(job.percentage) || 0)));
        const entry = sums[key] || (sums[key] = { count: 0, total: 0 });
        entry.count++;
        entry.total += percent;
    }
    const out = {};
    for (const key of Object.keys(sums)) {
        out[key] = { count: sums[key].count, progress: Math.floor(sums[key].total / sums[key].count) / 100 };
    }
    return out;
}

// Merges live Unity LauncherEntry state (org.plasmafusion.launcherentry) with local overrides
// (the debugAction badge: test hook). Overrides win per desktop id; neither input is changed.
function mergeEntries(live, overrides) {
    return Object.assign({}, live || {}, overrides || {});
}

// Selects the dock entry for a task's AppId. On Plasma 6.8 AppId is already the desktop entry
// name (e.g. "org.telegram.desktop"), whereas older task models include the ".desktop" filename
// suffix (e.g. "org.telegram.desktop.desktop" or "firefox.desktop"). Check the exact AppId first
// so names ending in ".desktop" match verbatim, then fall back to stripping one ".desktop" suffix.
function entryFor(entries, appId) {
    if (!entries) {
        return null;
    }
    const raw = String(appId || "");
    if (raw === "") {
        return null;
    }
    if (Object.prototype.hasOwnProperty.call(entries, raw)) {
        return entries[raw];
    }
    const stripped = raw.replace(/\.desktop$/, "");
    if (stripped !== "" && stripped !== raw && Object.prototype.hasOwnProperty.call(entries, stripped)) {
        return entries[stripped];
    }
    return null;
}

// The dock's per-app state ({count, countVisible, progress, progressVisible, urgent}, drawn by
// TaskItem) with the job progress added: an app's own progress (a Unity LauncherEntry) wins, the
// job progress fills in where it shows none. Neither input is changed.
function withJobs(entries, jobs) {
    const out = Object.assign({}, entries || {});
    for (const key of Object.keys(jobs || {})) {
        const targetKey = !Object.prototype.hasOwnProperty.call(out, key)
                          && Object.prototype.hasOwnProperty.call(out, key + ".desktop")
            ? key + ".desktop" : key;
        const own = out[targetKey];
        if (own && own.progressVisible === true) {
            continue;
        }
        out[targetKey] = Object.assign({ count: 0, countVisible: false, urgent: false }, own || {},
                                       { progress: jobs[key].progress, progressVisible: true });
    }
    return out;
}
