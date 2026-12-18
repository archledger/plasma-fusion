/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Single-transaction libalpm helper for Arch Linux --full-restore and full-Arch uninstall.
    Reads host pacman configuration via pacman-conf, updates sync databases, verifies the
    build snapshot and prepared transaction targets strictly, commits once, and re-verifies
    the resulting local database from a fresh libalpm handle before returning 0.
*/
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include <alpm.h>
#include <alpm_list.h>

#include <ctype.h>
#include <errno.h>
#include <fnmatch.h>
#include <limits.h>
#include <signal.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#define PF_SEVEN_COUNT 8
#define PF_MAX_REPOS 64
#define PF_MAX_DEPS 4096
#define PF_MAX_REMOVES 16
#define PF_MAX_NAME 128
#define PF_MAX_VER 128
#define PF_MAX_SHA256 65
#define PF_MAX_PATH 4096

enum pf_mode {
    PF_MODE_RESTORE = 0,
    PF_MODE_UNINSTALL = 1,
};

struct pf_manifest_repo {
    char name[PF_MAX_NAME];
    char sha256[PF_MAX_SHA256];
};

struct pf_manifest_dep {
    char repo[PF_MAX_NAME];
    char name[PF_MAX_NAME];
    char ver[PF_MAX_VER];
};

struct pf_manifest_pkg {
    char name[PF_MAX_NAME];
    char ver[PF_MAX_VER];
    char path[PF_MAX_PATH];
};

struct pf_manifest {
    struct pf_manifest_repo repos[PF_MAX_REPOS];
    size_t repo_count;
    char kwin_repo[PF_MAX_NAME];
    char kwin_ver[PF_MAX_VER];
    struct pf_manifest_pkg pkgs[PF_SEVEN_COUNT];
    struct pf_manifest_dep *deps;
    size_t dep_count;
    size_t dep_cap;
};

static void pf_manifest_free(struct pf_manifest *m)
{
    if (m == NULL) {
        return;
    }
    free(m->deps);
    m->deps = NULL;
    m->dep_count = 0;
    m->dep_cap = 0;
}

struct pf_prep_pkg {
    const char *name;
    const char *version;
    alpm_pkgfrom_t origin;
    const char *repo_name;
    const char *filename;
    const char *installed_version;
    bool has_xdata_set;
};

struct pf_expected_held {
    const char *name;
    bool was_installed;
    bool needs_upgrade;
    const char *expected_repo;
    const char *expected_ver;
};

static const char *const PF_SEVEN_PKGS[PF_SEVEN_COUNT] = {
    "plasma-fusion",
    "plasma-fusion-decoration",
    "plasma-fusion-settings",
    "plasma-fusion-navigation",
    "plasma-fusion-quicklook",
    "plasma-fusion-copytext",
    "plasma-fusion-style",
    "plasma-fusion-launcherentry",
};

static void pf_set_err(char *err, size_t errcap, const char *fmt, ...)
{
    if (err == NULL || errcap == 0) {
        return;
    }
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(err, errcap, fmt, ap);
    va_end(ap);
}

static int pf_copy_str(char *dst, size_t cap, const char *src)
{
    if (dst == NULL || cap == 0 || src == NULL) {
        return -1;
    }
    size_t len = strlen(src);
    if (len >= cap) {
        return -1;
    }
    memcpy(dst, src, len + 1);
    return 0;
}

static int pf_find_seven_index(const char *name)
{
    if (name == NULL) {
        return -1;
    }
    for (int i = 0; i < PF_SEVEN_COUNT; ++i) {
        if (strcmp(name, PF_SEVEN_PKGS[i]) == 0) {
            return i;
        }
    }
    return -1;
}

static int pf_parse_pkgrel_raw(const char *ver, long *out_rel)
{
    if (ver == NULL || ver[0] == '\0') {
        return -1;
    }
    const char *dash = strrchr(ver, '-');
    if (dash == NULL || dash == ver || dash[1] == '\0') {
        return -1;
    }
    const char *rel = dash + 1;
    for (const char *p = rel; *p != '\0'; ++p) {
        if (*p < '0' || *p > '9') {
            return -1;
        }
    }
    errno = 0;
    char *end = NULL;
    long val = strtol(rel, &end, 10);
    if (errno == ERANGE || end == rel || *end != '\0') {
        return -1;
    }
    if (out_rel != NULL) {
        *out_rel = val;
    }
    return 0;
}

static int pf_parse_pkgrel_stock(const char *ver, long *out_rel)
{
    long val = 0;
    if (pf_parse_pkgrel_raw(ver, &val) != 0) {
        return -1;
    }
    if (val < 1 || val > 99) {
        return -1;
    }
    if (out_rel != NULL) {
        *out_rel = val;
    }
    return 0;
}

static int pf_strip_pkgrel(const char *ver, char *buf, size_t cap)
{
    if (ver == NULL || ver[0] == '\0' || buf == NULL || cap == 0) {
        return -1;
    }
    const char *dash = strrchr(ver, '-');
    size_t len = 0;
    if (dash != NULL) {
        if (dash == ver || dash[1] == '\0') {
            return -1;
        }
        len = (size_t)(dash - ver);
    } else {
        len = strlen(ver);
    }
    if (len >= cap) {
        return -1;
    }
    memcpy(buf, ver, len);
    buf[len] = '\0';
    return 0;
}

static int pf_upstream_version(const char *ver, char *buf, size_t cap)
{
    if (ver == NULL || ver[0] == '\0' || buf == NULL || cap == 0) {
        return -1;
    }
    const char *start = ver;
    const char *colon = strchr(ver, ':');
    if (colon != NULL) {
        if (colon == ver || colon[1] == '\0') {
            return -1;
        }
        for (const char *p = ver; p < colon; ++p) {
            if (*p < '0' || *p > '9') {
                return -1;
            }
        }
        start = colon + 1;
    }
    return pf_strip_pkgrel(start, buf, cap);
}

static int pf_normalize_sha256(const char *src, char *dst, size_t cap)
{
    if (src == NULL || dst == NULL || cap < PF_MAX_SHA256) {
        return -1;
    }
    if (strlen(src) != 64) {
        return -1;
    }
    for (size_t i = 0; i < 64; ++i) {
        unsigned char c = (unsigned char)src[i];
        if (!isxdigit(c)) {
            return -1;
        }
        dst[i] = (char)tolower(c);
    }
    dst[64] = '\0';
    return 0;
}

static int pf_split_tsv_line(char *line, char **fields, size_t max_fields, size_t *out_count)
{
    size_t count = 0;
    char *cur = line;
    for (;;) {
        if (count >= max_fields) {
            return -1;
        }
        fields[count++] = cur;
        char *tab = strchr(cur, '\t');
        if (tab == NULL) {
            break;
        }
        *tab = '\0';
        cur = tab + 1;
    }
    *out_count = count;
    return 0;
}

static int pf_parse_manifest(const char *path, struct pf_manifest *m, char *err, size_t errcap)
{
    if (path == NULL || m == NULL) {
        pf_set_err(err, errcap, "invalid manifest arguments");
        return -1;
    }
    memset(m, 0, sizeof(*m));

    FILE *fp = fopen(path, "r");
    if (fp == NULL) {
        pf_set_err(err, errcap, "cannot open manifest %s: %s", path, strerror(errno));
        return -1;
    }

    bool saw_kwin_repo = false;
    bool saw_kwin_ver = false;
    bool seen_pkg[PF_SEVEN_COUNT] = {false};
    char *line = NULL;
    size_t line_cap = 0;
    ssize_t nread = 0;
    size_t lineno = 0;
    int rc = -1;

    while ((nread = getline(&line, &line_cap, fp)) != -1) {
        ++lineno;
        if ((size_t)nread != strlen(line)) {
            pf_set_err(err, errcap, "manifest line %zu contains NUL byte", lineno);
            goto out;
        }
        if (nread > 0 && line[nread - 1] == '\n') {
            line[--nread] = '\0';
        }
        if (strchr(line, '\r') != NULL) {
            pf_set_err(err, errcap, "manifest line %zu contains carriage return", lineno);
            goto out;
        }
        if (line[0] == '\0') {
            pf_set_err(err, errcap, "manifest line %zu is empty", lineno);
            goto out;
        }

        char *fields[5];
        size_t nf = 0;
        if (pf_split_tsv_line(line, fields, 5, &nf) != 0) {
            pf_set_err(err, errcap, "manifest line %zu has too many columns", lineno);
            goto out;
        }

        if (strcmp(fields[0], "repo") == 0) {
            if (nf != 3 || fields[1][0] == '\0' || strchr(fields[1], '/') != NULL) {
                pf_set_err(err, errcap, "manifest line %zu has invalid repo record", lineno);
                goto out;
            }
            if (m->repo_count >= PF_MAX_REPOS) {
                pf_set_err(err, errcap, "manifest exceeds %d repositories", PF_MAX_REPOS);
                goto out;
            }
            for (size_t i = 0; i < m->repo_count; ++i) {
                if (strcmp(m->repos[i].name, fields[1]) == 0) {
                    pf_set_err(err, errcap, "manifest duplicates repository '%s'", fields[1]);
                    goto out;
                }
            }
            struct pf_manifest_repo *r = &m->repos[m->repo_count];
            if (pf_copy_str(r->name, sizeof(r->name), fields[1]) != 0 || pf_normalize_sha256(fields[2], r->sha256, sizeof(r->sha256)) != 0) {
                pf_set_err(err, errcap, "manifest line %zu has invalid repo name or SHA-256", lineno);
                goto out;
            }
            ++m->repo_count;
        } else if (strcmp(fields[0], "kwin_repo") == 0) {
            if (nf != 2 || fields[1][0] == '\0' || saw_kwin_repo) {
                pf_set_err(err, errcap, "manifest line %zu has invalid or duplicate kwin_repo", lineno);
                goto out;
            }
            if (pf_copy_str(m->kwin_repo, sizeof(m->kwin_repo), fields[1]) != 0) {
                pf_set_err(err, errcap, "manifest kwin_repo too long");
                goto out;
            }
            saw_kwin_repo = true;
        } else if (strcmp(fields[0], "kwin_ver") == 0) {
            if (nf != 2 || fields[1][0] == '\0' || saw_kwin_ver) {
                pf_set_err(err, errcap, "manifest line %zu has invalid or duplicate kwin_ver", lineno);
                goto out;
            }
            if (pf_copy_str(m->kwin_ver, sizeof(m->kwin_ver), fields[1]) != 0) {
                pf_set_err(err, errcap, "manifest kwin_ver too long");
                goto out;
            }
            saw_kwin_ver = true;
        } else if (strcmp(fields[0], "pkg") == 0) {
            if (nf != 4 || fields[1][0] == '\0' || fields[2][0] == '\0' || fields[3][0] != '/') {
                pf_set_err(err, errcap, "manifest line %zu has invalid pkg record", lineno);
                goto out;
            }
            int idx = pf_find_seven_index(fields[1]);
            if (idx < 0) {
                pf_set_err(err, errcap, "manifest line %zu names unexpected pkg '%s'", lineno, fields[1]);
                goto out;
            }
            if (seen_pkg[idx]) {
                pf_set_err(err, errcap, "manifest duplicates pkg '%s'", fields[1]);
                goto out;
            }
            struct pf_manifest_pkg *p = &m->pkgs[idx];
            if (pf_copy_str(p->name, sizeof(p->name), fields[1]) != 0 || pf_copy_str(p->ver, sizeof(p->ver), fields[2]) != 0
                || pf_copy_str(p->path, sizeof(p->path), fields[3]) != 0) {
                pf_set_err(err, errcap, "manifest line %zu exceeds field limits", lineno);
                goto out;
            }
            seen_pkg[idx] = true;
        } else if (strcmp(fields[0], "dep") == 0) {
            if (nf != 4 || fields[1][0] == '\0' || strchr(fields[1], '/') != NULL || fields[2][0] == '\0' || fields[3][0] == '\0') {
                pf_set_err(err, errcap, "manifest line %zu has invalid dep record", lineno);
                goto out;
            }
            if (m->dep_count >= PF_MAX_DEPS) {
                pf_set_err(err, errcap, "manifest exceeds %d dep entries", PF_MAX_DEPS);
                goto out;
            }
            for (size_t i = 0; i < m->dep_count; ++i) {
                if (strcmp(m->deps[i].name, fields[2]) == 0) {
                    pf_set_err(err, errcap, "manifest duplicates dep '%s'", fields[2]);
                    goto out;
                }
            }
            if (m->dep_count == m->dep_cap) {
                size_t new_cap = (m->dep_cap == 0) ? 64 : m->dep_cap * 2;
                if (new_cap > PF_MAX_DEPS) {
                    new_cap = PF_MAX_DEPS;
                }
                struct pf_manifest_dep *grown = realloc(m->deps, new_cap * sizeof(*grown));
                if (grown == NULL) {
                    pf_set_err(err, errcap, "out of memory parsing manifest dep entries");
                    goto out;
                }
                m->deps = grown;
                m->dep_cap = new_cap;
            }
            struct pf_manifest_dep *d = &m->deps[m->dep_count];
            if (pf_copy_str(d->repo, sizeof(d->repo), fields[1]) != 0 || pf_copy_str(d->name, sizeof(d->name), fields[2]) != 0
                || pf_copy_str(d->ver, sizeof(d->ver), fields[3]) != 0) {
                pf_set_err(err, errcap, "manifest line %zu exceeds dep field limits", lineno);
                goto out;
            }
            ++m->dep_count;
        } else {
            pf_set_err(err, errcap, "manifest line %zu has unknown key '%s'", lineno, fields[0]);
            goto out;
        }
    }

    if (ferror(fp)) {
        pf_set_err(err, errcap, "error reading manifest %s", path);
        goto out;
    }
    if (m->repo_count == 0) {
        pf_set_err(err, errcap, "manifest has no repository entries");
        goto out;
    }
    if (!saw_kwin_repo || !saw_kwin_ver) {
        pf_set_err(err, errcap, "manifest is missing kwin_repo or kwin_ver");
        goto out;
    }
    bool found_kwin_repo = false;
    for (size_t i = 0; i < m->repo_count; ++i) {
        if (strcmp(m->repos[i].name, m->kwin_repo) == 0) {
            found_kwin_repo = true;
            break;
        }
    }
    if (!found_kwin_repo) {
        pf_set_err(err, errcap, "manifest kwin_repo '%s' is not in repo list", m->kwin_repo);
        goto out;
    }
    for (size_t i = 0; i < m->dep_count; ++i) {
        bool found_dep_repo = false;
        for (size_t j = 0; j < m->repo_count; ++j) {
            if (strcmp(m->repos[j].name, m->deps[i].repo) == 0) {
                found_dep_repo = true;
                break;
            }
        }
        if (!found_dep_repo) {
            pf_set_err(err, errcap, "manifest dep '%s' names repo '%s' not in repo list", m->deps[i].name, m->deps[i].repo);
            goto out;
        }
    }
    for (int i = 0; i < PF_SEVEN_COUNT; ++i) {
        if (!seen_pkg[i]) {
            pf_set_err(err, errcap, "manifest is missing pkg '%s'", PF_SEVEN_PKGS[i]);
            goto out;
        }
    }

    rc = 0;
out:
    if (rc != 0) {
        pf_manifest_free(m);
    }
    free(line);
    fclose(fp);
    return rc;
}

static int pf_check_built_against_kwin(const char *path, const char *want_upstream, char *err, size_t errcap)
{
    if (path == NULL || want_upstream == NULL || want_upstream[0] == '\0') {
        pf_set_err(err, errcap, "invalid built-against check arguments");
        return -1;
    }

    FILE *fp = fopen(path, "r");
    if (fp == NULL) {
        pf_set_err(err, errcap, "missing built-against record %s: %s", path, strerror(errno));
        return -1;
    }

    bool saw_kwin = false;
    char *line = NULL;
    size_t line_cap = 0;
    ssize_t nread = 0;
    int rc = -1;

    while ((nread = getline(&line, &line_cap, fp)) != -1) {
        if (nread > 0 && line[nread - 1] == '\n') {
            line[--nread] = '\0';
        }
        if (strncmp(line, "kwin=", 5) == 0) {
            if (saw_kwin) {
                pf_set_err(err, errcap, "duplicate kwin= line in %s", path);
                goto out;
            }
            const char *val = line + 5;
            if (val[0] == '\0') {
                pf_set_err(err, errcap, "empty kwin= line in %s", path);
                goto out;
            }
            if (strstr(val, ".pf") != NULL) {
                pf_set_err(err, errcap, "%s records fork KWin version '%s'", path, val);
                goto out;
            }
            if (strcmp(val, want_upstream) != 0) {
                pf_set_err(err, errcap, "%s has kwin=%s, expected kwin=%s", path, val, want_upstream);
                goto out;
            }
            saw_kwin = true;
        }
    }

    if (ferror(fp)) {
        pf_set_err(err, errcap, "error reading %s", path);
        goto out;
    }
    if (!saw_kwin) {
        pf_set_err(err, errcap, "%s lacks kwin= line", path);
        goto out;
    }

    rc = 0;
out:
    free(line);
    fclose(fp);
    return rc;
}

static int pf_parse_siglevel_token(const char *tok, int *level)
{
    if (tok == NULL || level == NULL) {
        return -1;
    }
    if (strcmp(tok, "PackageRequired") == 0) {
        *level |= ALPM_SIG_PACKAGE;
        *level &= ~ALPM_SIG_PACKAGE_OPTIONAL;
    } else if (strcmp(tok, "PackageOptional") == 0) {
        *level |= (ALPM_SIG_PACKAGE | ALPM_SIG_PACKAGE_OPTIONAL);
    } else if (strcmp(tok, "PackageNever") == 0) {
        *level &= ~(ALPM_SIG_PACKAGE | ALPM_SIG_PACKAGE_OPTIONAL);
    } else if (strcmp(tok, "PackageTrustedOnly") == 0) {
        *level &= ~(ALPM_SIG_PACKAGE_MARGINAL_OK | ALPM_SIG_PACKAGE_UNKNOWN_OK);
    } else if (strcmp(tok, "PackageTrustAll") == 0) {
        *level |= (ALPM_SIG_PACKAGE_MARGINAL_OK | ALPM_SIG_PACKAGE_UNKNOWN_OK);
    } else if (strcmp(tok, "DatabaseRequired") == 0) {
        *level |= ALPM_SIG_DATABASE;
        *level &= ~ALPM_SIG_DATABASE_OPTIONAL;
    } else if (strcmp(tok, "DatabaseOptional") == 0) {
        *level |= (ALPM_SIG_DATABASE | ALPM_SIG_DATABASE_OPTIONAL);
    } else if (strcmp(tok, "DatabaseNever") == 0) {
        *level &= ~(ALPM_SIG_DATABASE | ALPM_SIG_DATABASE_OPTIONAL);
    } else if (strcmp(tok, "DatabaseTrustedOnly") == 0) {
        *level &= ~(ALPM_SIG_DATABASE_MARGINAL_OK | ALPM_SIG_DATABASE_UNKNOWN_OK);
    } else if (strcmp(tok, "DatabaseTrustAll") == 0) {
        *level |= (ALPM_SIG_DATABASE_MARGINAL_OK | ALPM_SIG_DATABASE_UNKNOWN_OK);
    } else {
        return -1;
    }
    return 0;
}

static int pf_parse_usage_token(const char *tok, int *usage)
{
    if (tok == NULL || usage == NULL) {
        return -1;
    }
    if (strcmp(tok, "Sync") == 0) {
        *usage |= ALPM_DB_USAGE_SYNC;
    } else if (strcmp(tok, "Search") == 0) {
        *usage |= ALPM_DB_USAGE_SEARCH;
    } else if (strcmp(tok, "Install") == 0) {
        *usage |= ALPM_DB_USAGE_INSTALL;
    } else if (strcmp(tok, "Upgrade") == 0) {
        *usage |= ALPM_DB_USAGE_UPGRADE;
    } else if (strcmp(tok, "All") == 0) {
        *usage |= ALPM_DB_USAGE_ALL;
    } else {
        return -1;
    }
    return 0;
}

static bool pf_name_in_list(const char *name, const char *const *list, size_t count)
{
    for (size_t i = 0; i < count; ++i) {
        if (list[i] != NULL && strcmp(name, list[i]) == 0) {
            return true;
        }
    }
    return false;
}

static bool pf_name_matches_pattern_list(const char *name, const char *const *patterns, size_t count)
{
    if (name == NULL) {
        return false;
    }
    for (size_t i = 0; i < count; ++i) {
        if (patterns[i] != NULL && fnmatch(patterns[i], name, 0) == 0) {
            return true;
        }
    }
    return false;
}

static int pf_find_held_index(const char *name, const struct pf_expected_held *held, size_t held_count)
{
    for (size_t i = 0; i < held_count; ++i) {
        if (held[i].name != NULL && strcmp(name, held[i].name) == 0) {
            return (int)i;
        }
    }
    return -1;
}

static int pf_verify_prepared_lists(enum pf_mode mode,
                                    const char *exclude_repo,
                                    const char *kwin_repo,
                                    const char *kwin_ver,
                                    const struct pf_manifest *manifest,
                                    const struct pf_expected_held *held,
                                    size_t held_count,
                                    const char *const *expected_removes,
                                    size_t expected_remove_count,
                                    const char *const *holdpkgs,
                                    size_t holdpkg_count,
                                    const struct pf_prep_pkg *adds,
                                    size_t add_count,
                                    const char *const *removes,
                                    size_t remove_count,
                                    char *err,
                                    size_t errcap)
{
    if (kwin_repo == NULL || kwin_ver == NULL) {
        pf_set_err(err, errcap, "missing expected kwin target");
        return -1;
    }
    if (mode == PF_MODE_RESTORE && manifest == NULL) {
        pf_set_err(err, errcap, "missing manifest for restore prepare verification");
        return -1;
    }

    for (size_t i = 0; i < remove_count; ++i) {
        if (removes[i] == NULL) {
            pf_set_err(err, errcap, "NULL entry in prepared removal list");
            return -1;
        }
        for (size_t j = 0; j < i; ++j) {
            if (strcmp(removes[i], removes[j]) == 0) {
                pf_set_err(err, errcap, "duplicate prepared removal '%s'", removes[i]);
                return -1;
            }
        }
        if (!pf_name_in_list(removes[i], expected_removes, expected_remove_count)) {
            pf_set_err(err, errcap, "unexpected package queued for removal: %s", removes[i]);
            return -1;
        }
        if (pf_name_matches_pattern_list(removes[i], holdpkgs, holdpkg_count)) {
            pf_set_err(err, errcap, "HoldPkg package queued for removal: %s", removes[i]);
            return -1;
        }
    }
    for (size_t i = 0; i < expected_remove_count; ++i) {
        if (!pf_name_in_list(expected_removes[i], removes, remove_count)) {
            pf_set_err(err, errcap, "expected removal missing from prepared transaction: %s", expected_removes[i]);
            return -1;
        }
    }

    bool *seen_held = held_count > 0 ? calloc(held_count, sizeof(*seen_held)) : NULL;
    if (held_count > 0 && seen_held == NULL) {
        pf_set_err(err, errcap, "out of memory allocating held verification state");
        return -1;
    }

    bool saw_kwin = false;
    bool seen_seven[PF_SEVEN_COUNT] = {false};
    int rc = -1;

    for (size_t i = 0; i < add_count; ++i) {
        const struct pf_prep_pkg *p = &adds[i];
        if (p->name == NULL || p->version == NULL) {
            pf_set_err(err, errcap, "invalid entry in prepared add list");
            goto out;
        }
        for (size_t j = 0; j < i; ++j) {
            if (strcmp(p->name, adds[j].name) == 0) {
                pf_set_err(err, errcap, "duplicate package in prepared add list: %s", p->name);
                goto out;
            }
        }
        if (strcmp(p->name, "kwin-fusion") == 0 || strcmp(p->name, "plasma-fusion-full") == 0) {
            pf_set_err(err, errcap, "forbidden full package in prepared add list: %s", p->name);
            goto out;
        }
        if (p->origin == ALPM_PKG_FROM_SYNCDB && exclude_repo != NULL && p->repo_name != NULL && strcmp(p->repo_name, exclude_repo) == 0) {
            pf_set_err(err, errcap, "package '%s' originates from excluded repo '%s'", p->name, exclude_repo);
            goto out;
        }

        int seven_idx = pf_find_seven_index(p->name);
        if (seven_idx >= 0 || strncmp(p->name, "plasma-fusion", 13) == 0) {
            if (mode == PF_MODE_UNINSTALL) {
                pf_set_err(err, errcap, "uninstall mode must not add plasma-fusion package '%s'", p->name);
                goto out;
            }
            if (seven_idx < 0) {
                pf_set_err(err, errcap, "unexpected plasma-fusion package in add list: %s", p->name);
                goto out;
            }
            if (p->origin != ALPM_PKG_FROM_FILE) {
                pf_set_err(err, errcap, "staged package '%s' was not loaded from file", p->name);
                goto out;
            }
            const struct pf_manifest_pkg *mp = &manifest->pkgs[seven_idx];
            if (p->filename == NULL || strcmp(p->filename, mp->path) != 0) {
                pf_set_err(err, errcap, "staged package '%s' filename mismatch", p->name);
                goto out;
            }
            if (p->has_xdata_set) {
                pf_set_err(err, errcap, "staged package '%s' carries full-profile xdata set=", p->name);
                goto out;
            }
            long rel = 0;
            if (pf_parse_pkgrel_stock(p->version, &rel) != 0) {
                pf_set_err(err, errcap, "staged package '%s' version '%s' is not stock pkgrel (1..99)", p->name, p->version);
                goto out;
            }
            if (strcmp(p->version, mp->ver) != 0) {
                pf_set_err(err, errcap, "staged package '%s' version '%s' != manifest '%s'", p->name, p->version, mp->ver);
                goto out;
            }
            seen_seven[seven_idx] = true;
            continue;
        }

        if (strcmp(p->name, "kwin") == 0) {
            if (p->origin != ALPM_PKG_FROM_SYNCDB || p->repo_name == NULL) {
                pf_set_err(err, errcap, "stock kwin did not originate from sync database");
                goto out;
            }
            if (strcmp(p->repo_name, kwin_repo) != 0) {
                pf_set_err(err, errcap, "prepared kwin comes from repo '%s', expected '%s'", p->repo_name, kwin_repo);
                goto out;
            }
            if (strcmp(p->version, kwin_ver) != 0) {
                pf_set_err(err, errcap, "prepared kwin version '%s' != expected '%s'", p->version, kwin_ver);
                goto out;
            }
            if (p->installed_version != NULL && alpm_pkg_vercmp(p->version, p->installed_version) < 0) {
                pf_set_err(err, errcap, "unexpected downgrade of 'kwin' (%s -> %s)", p->installed_version, p->version);
                goto out;
            }
            saw_kwin = true;
            continue;
        }

        int held_idx = pf_find_held_index(p->name, held, held_count);
        if (held_idx >= 0) {
            const struct pf_expected_held *eh = &held[held_idx];
            if (!eh->was_installed) {
                pf_set_err(err, errcap, "absent held member '%s' was pulled into transaction", p->name);
                goto out;
            }
            if (p->origin != ALPM_PKG_FROM_SYNCDB || p->repo_name == NULL) {
                pf_set_err(err, errcap, "held member '%s' did not originate from sync database", p->name);
                goto out;
            }
            if (eh->expected_repo == NULL || strcmp(p->repo_name, eh->expected_repo) != 0) {
                pf_set_err(err, errcap, "held member '%s' repo '%s' != expected '%s'", p->name, p->repo_name, eh->expected_repo ? eh->expected_repo : "(null)");
                goto out;
            }
            if (eh->expected_ver == NULL || strcmp(p->version, eh->expected_ver) != 0) {
                pf_set_err(err, errcap, "held member '%s' version '%s' != expected '%s'", p->name, p->version, eh->expected_ver ? eh->expected_ver : "(null)");
                goto out;
            }
            seen_held[held_idx] = true;
            continue;
        }

        if (p->installed_version != NULL && alpm_pkg_vercmp(p->version, p->installed_version) < 0) {
            pf_set_err(err, errcap, "unexpected downgrade of '%s' (%s -> %s)", p->name, p->installed_version, p->version);
            goto out;
        }
    }

    if (!saw_kwin) {
        pf_set_err(err, errcap, "stock kwin is missing from prepared add list");
        goto out;
    }
    if (mode == PF_MODE_RESTORE) {
        for (int i = 0; i < PF_SEVEN_COUNT; ++i) {
            if (!seen_seven[i]) {
                pf_set_err(err, errcap, "staged package '%s' is missing from prepared add list", PF_SEVEN_PKGS[i]);
                goto out;
            }
        }
    }
    for (size_t i = 0; i < held_count; ++i) {
        if (held[i].was_installed && held[i].needs_upgrade && !seen_held[i]) {
            pf_set_err(err, errcap, "held member '%s' upgrade was skipped", held[i].name);
            goto out;
        }
    }

    rc = 0;
out:
    free(seen_held);
    return rc;
}

struct pf_strlist {
    char **items;
    size_t count;
    size_t cap;
};

static int pf_strlist_push(struct pf_strlist *list, const char *val)
{
    if (val == NULL) {
        return -1;
    }
    if (list->count == list->cap) {
        size_t next_cap = 8;
        if (list->cap > 0) {
            if (list->cap > SIZE_MAX / 2 / sizeof(char *)) {
                return -1;
            }
            next_cap = list->cap * 2;
        }
        char **grown = realloc(list->items, next_cap * sizeof(char *));
        if (grown == NULL) {
            return -1;
        }
        list->items = grown;
        list->cap = next_cap;
    }
    char *dup = strdup(val);
    if (dup == NULL) {
        return -1;
    }
    list->items[list->count++] = dup;
    return 0;
}

static int pf_strlist_push_unique(struct pf_strlist *list, const char *val)
{
    for (size_t i = 0; i < list->count; ++i) {
        if (strcmp(list->items[i], val) == 0) {
            return 0;
        }
    }
    return pf_strlist_push(list, val);
}

static void pf_strlist_free(struct pf_strlist *list)
{
    for (size_t i = 0; i < list->count; ++i) {
        free(list->items[i]);
    }
    free(list->items);
    list->items = NULL;
    list->count = 0;
    list->cap = 0;
}

static bool pf_is_kwin_fusion_held_dep(const alpm_depend_t *dep)
{
    if (dep == NULL || dep->name == NULL || dep->name[0] == '\0') {
        return false;
    }
    if (dep->mod != ALPM_DEP_MOD_LT && dep->mod != ALPM_DEP_MOD_GE) {
        return false;
    }
    if (strncmp(dep->name, "qt6-", 4) == 0) {
        return false;
    }
    if (strcmp(dep->name, "kwin-fusion") == 0 || strcmp(dep->name, "kwin") == 0 || strncmp(dep->name, "plasma-fusion", 13) == 0) {
        return false;
    }
    return true;
}

static int pf_collect_kwin_fusion_held_deps(alpm_list_t *depends, struct pf_strlist *held_names)
{
    for (alpm_list_t *it = depends; it != NULL; it = it->next) {
        const alpm_depend_t *dep = (const alpm_depend_t *)it->data;
        if (!pf_is_kwin_fusion_held_dep(dep)) {
            continue;
        }
        if (pf_strlist_push_unique(held_names, dep->name) != 0) {
            return -1;
        }
    }
    return 0;
}

#ifndef PF_ARCH_RESTORE_TESTING

static volatile sig_atomic_t g_signal_received = 0;
static _Atomic(alpm_handle_t *) g_active_handle = NULL;

static void pf_handle_signal(int sig)
{
    g_signal_received = sig;
    alpm_handle_t *h = atomic_load_explicit(&g_active_handle, memory_order_relaxed);
    atomic_signal_fence(memory_order_acquire);
    if (h != NULL) {
        alpm_trans_interrupt(h);
    }
}

static int pf_install_signals(void)
{
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = pf_handle_signal;
    sigemptyset(&sa.sa_mask);
    if (sigaction(SIGINT, &sa, NULL) != 0 || sigaction(SIGTERM, &sa, NULL) != 0) {
        return -1;
    }
    return 0;
}

struct pf_cb_state {
    int saw_transaction_done;
    int unexpected_question;
    char question_desc[512];
};

static void pf_cb_log(void *ctx, alpm_loglevel_t level, const char *fmt, va_list args)
{
    (void)ctx;
    if (fmt == NULL || fmt[0] == '\0') {
        return;
    }
    if (level & ALPM_LOG_ERROR) {
        fprintf(stderr, "alpm error: ");
        vfprintf(stderr, fmt, args);
    } else if (level & ALPM_LOG_WARNING) {
        fprintf(stderr, "alpm warning: ");
        vfprintf(stderr, fmt, args);
    }
}

static void pf_interrupt_if_signaled(void)
{
    if (g_signal_received != 0) {
        alpm_handle_t *h = atomic_load_explicit(&g_active_handle, memory_order_acquire);
        if (h != NULL) {
            alpm_trans_interrupt(h);
        }
    }
}

static void pf_cb_progress(void *ctx, alpm_progress_t progress, const char *pkg, int percent, size_t howmany, size_t current)
{
    (void)ctx;
    (void)progress;
    (void)pkg;
    (void)percent;
    (void)howmany;
    (void)current;
    pf_interrupt_if_signaled();
}

static void pf_cb_dl(void *ctx, const char *filename, alpm_download_event_type_t event, void *data)
{
    (void)ctx;
    (void)filename;
    (void)event;
    (void)data;
    pf_interrupt_if_signaled();
}

static void pf_cb_event(void *ctx, alpm_event_t *event)
{
    struct pf_cb_state *st = (struct pf_cb_state *)ctx;
    pf_interrupt_if_signaled();
    if (event == NULL) {
        return;
    }
#ifdef PF_TEST_HOOKS
    {
        const char *fault = getenv("PF_TEST_COMMIT_FAULT");
        if (fault != NULL && g_signal_received == 0
            && ((strcmp(fault, "signal_before_tx") == 0 && event->type == ALPM_EVENT_INTEGRITY_START)
                || (strcmp(fault, "signal_before_tx_load") == 0 && event->type == ALPM_EVENT_LOAD_START)
                || (strcmp(fault, "signal_before_tx_fileconflicts") == 0 && event->type == ALPM_EVENT_FILECONFLICTS_START))) {
            raise(SIGINT);
            pf_interrupt_if_signaled();
        }
    }
#endif
    switch (event->type) {
    case ALPM_EVENT_TRANSACTION_DONE: {
        bool suppress_done = false;
#ifdef PF_TEST_HOOKS
        const char *fault = getenv("PF_TEST_COMMIT_FAULT");
        if (fault != NULL && strcmp(fault, "drop_done_event") == 0) {
            suppress_done = true;
        }
#endif
        if (!suppress_done && st != NULL) {
            st->saw_transaction_done = 1;
        }
        break;
    }
    case ALPM_EVENT_PACKAGE_OPERATION_START: {
        alpm_event_package_operation_t *e = &event->package_operation;
        switch (e->operation) {
        case ALPM_PACKAGE_INSTALL:
            printf("installing %s (%s)...\n", alpm_pkg_get_name(e->newpkg), alpm_pkg_get_version(e->newpkg));
            break;
        case ALPM_PACKAGE_UPGRADE:
            printf("upgrading %s (%s -> %s)...\n", alpm_pkg_get_name(e->newpkg), alpm_pkg_get_version(e->oldpkg), alpm_pkg_get_version(e->newpkg));
            break;
        case ALPM_PACKAGE_REINSTALL:
            printf("reinstalling %s (%s)...\n", alpm_pkg_get_name(e->newpkg), alpm_pkg_get_version(e->newpkg));
            break;
        case ALPM_PACKAGE_DOWNGRADE:
            printf("downgrading %s (%s -> %s)...\n", alpm_pkg_get_name(e->newpkg), alpm_pkg_get_version(e->oldpkg), alpm_pkg_get_version(e->newpkg));
            break;
        case ALPM_PACKAGE_REMOVE:
            printf("removing %s (%s)...\n", alpm_pkg_get_name(e->oldpkg), alpm_pkg_get_version(e->oldpkg));
            break;
        }
        break;
    }
    case ALPM_EVENT_PACKAGE_OPERATION_DONE: {
#ifdef PF_TEST_HOOKS
        alpm_event_package_operation_t *e = &event->package_operation;
        const char *fault = getenv("PF_TEST_COMMIT_FAULT");
        if (fault != NULL && strcmp(fault, "fail_after_remove") == 0 && e->operation == ALPM_PACKAGE_REMOVE && e->oldpkg != NULL
            && strcmp(alpm_pkg_get_name(e->oldpkg), "kwin-fusion") == 0) {
            alpm_handle_t *h = atomic_load_explicit(&g_active_handle, memory_order_acquire);
            if (h != NULL) {
                alpm_trans_interrupt(h);
            }
        }
#else
        (void)event;
#endif
        break;
    }
    case ALPM_EVENT_SCRIPTLET_INFO:
        if (event->scriptlet_info.line != NULL) {
            printf("%s", event->scriptlet_info.line);
        }
        break;
    case ALPM_EVENT_PACNEW_CREATED:
        if (event->pacnew_created.file != NULL) {
            printf("warning: %s installed as %s.pacnew\n", event->pacnew_created.file, event->pacnew_created.file);
        }
        break;
    case ALPM_EVENT_PACSAVE_CREATED:
        if (event->pacsave_created.file != NULL) {
            printf("warning: %s saved as %s.pacsave\n", event->pacsave_created.file, event->pacsave_created.file);
        }
        break;
    default:
        break;
    }
}

static void pf_cb_question(void *ctx, alpm_question_t *question)
{
    struct pf_cb_state *st = (struct pf_cb_state *)ctx;
    if (question == NULL) {
        return;
    }
    switch (question->type) {
    case ALPM_QUESTION_INSTALL_IGNOREPKG:
        question->install_ignorepkg.install = 0;
        if (question->install_ignorepkg.pkg != NULL) {
            fprintf(stderr, "alpm: skipping ignored package %s\n", alpm_pkg_get_name(question->install_ignorepkg.pkg));
        }
        break;
    case ALPM_QUESTION_REPLACE_PKG:
        question->replace.replace = 0;
        if (st != NULL) {
            st->unexpected_question = 1;
            snprintf(st->question_desc,
                     sizeof(st->question_desc),
                     "unexpected replacement prompt: %s -> %s",
                     question->replace.oldpkg ? alpm_pkg_get_name(question->replace.oldpkg) : "?",
                     question->replace.newpkg ? alpm_pkg_get_name(question->replace.newpkg) : "?");
        }
        break;
    case ALPM_QUESTION_CONFLICT_PKG:
        question->conflict.remove = 0;
        if (st != NULL) {
            st->unexpected_question = 1;
            snprintf(st->question_desc,
                     sizeof(st->question_desc),
                     "unexpected conflict prompt: %s vs %s",
                     (question->conflict.conflict && question->conflict.conflict->package1) ? alpm_pkg_get_name(question->conflict.conflict->package1) : "?",
                     (question->conflict.conflict && question->conflict.conflict->package2) ? alpm_pkg_get_name(question->conflict.conflict->package2) : "?");
        }
        break;
    case ALPM_QUESTION_CORRUPTED_PKG:
        question->corrupted.remove = 0;
        if (st != NULL) {
            st->unexpected_question = 1;
            snprintf(st->question_desc,
                     sizeof(st->question_desc),
                     "unexpected corrupted package prompt: %s",
                     question->corrupted.filepath ? question->corrupted.filepath : "?");
        }
        break;
    case ALPM_QUESTION_REMOVE_PKGS:
        question->remove_pkgs.skip = 0;
        if (st != NULL) {
            st->unexpected_question = 1;
            snprintf(st->question_desc, sizeof(st->question_desc), "unexpected unresolvable target removal prompt");
        }
        break;
    case ALPM_QUESTION_SELECT_PROVIDER:
        question->select_provider.use_index = 0;
        if (st != NULL) {
            st->unexpected_question = 1;
            snprintf(st->question_desc,
                     sizeof(st->question_desc),
                     "unexpected provider selection prompt for %s",
                     (question->select_provider.depend && question->select_provider.depend->name) ? question->select_provider.depend->name : "?");
        }
        break;
    case ALPM_QUESTION_IMPORT_KEY:
        question->import_key.import = 0;
        if (st != NULL) {
            st->unexpected_question = 1;
            snprintf(st->question_desc,
                     sizeof(st->question_desc),
                     "unexpected PGP key import prompt: %s",
                     question->import_key.fingerprint ? question->import_key.fingerprint : "?");
        }
        break;
    }
}

struct pf_repo_cfg {
    char *name;
    struct pf_strlist servers;
    struct pf_strlist cache_servers;
    int siglevel;
    bool has_siglevel;
    int usage;
    bool has_usage;
};

struct pf_pacman_config {
    char *rootdir;
    char *dbpath;
    char *gpgdir;
    char *logfile;
    char *download_user;
    struct pf_strlist cachedirs;
    struct pf_strlist hookdirs;
    struct pf_strlist arches;
    struct pf_strlist holdpkgs;
    struct pf_strlist ignorepkgs;
    struct pf_strlist ignoregroups;
    struct pf_strlist noupgrades;
    struct pf_strlist noextracts;
    bool checkspace;
    bool usesyslog;
    bool disable_dl_timeout;
    bool disable_sandbox_fs;
    bool disable_sandbox_syscalls;
    bool has_parallel_downloads;
    unsigned int parallel_downloads;
    bool has_siglevel;
    int siglevel;
    bool has_local_siglevel;
    int local_siglevel;
    bool has_remote_siglevel;
    int remote_siglevel;
    struct pf_repo_cfg *repos;
    size_t repo_count;
    size_t repo_cap;
};

static void pf_pacman_config_free(struct pf_pacman_config *cfg)
{
    free(cfg->rootdir);
    free(cfg->dbpath);
    free(cfg->gpgdir);
    free(cfg->logfile);
    free(cfg->download_user);
    pf_strlist_free(&cfg->cachedirs);
    pf_strlist_free(&cfg->hookdirs);
    pf_strlist_free(&cfg->arches);
    pf_strlist_free(&cfg->holdpkgs);
    pf_strlist_free(&cfg->ignorepkgs);
    pf_strlist_free(&cfg->ignoregroups);
    pf_strlist_free(&cfg->noupgrades);
    pf_strlist_free(&cfg->noextracts);
    for (size_t i = 0; i < cfg->repo_count; ++i) {
        free(cfg->repos[i].name);
        pf_strlist_free(&cfg->repos[i].servers);
        pf_strlist_free(&cfg->repos[i].cache_servers);
    }
    free(cfg->repos);
    memset(cfg, 0, sizeof(*cfg));
}

static int pf_replace_strdup(char **slot, const char *val)
{
    char *dup = strdup(val);
    if (dup == NULL) {
        return -1;
    }
    free(*slot);
    *slot = dup;
    return 0;
}

static struct pf_repo_cfg *pf_add_repo_cfg(struct pf_pacman_config *cfg, const char *name)
{
    if (cfg->repo_count == cfg->repo_cap) {
        size_t next_cap = 8;
        if (cfg->repo_cap > 0) {
            if (cfg->repo_cap > SIZE_MAX / 2 / sizeof(struct pf_repo_cfg)) {
                return NULL;
            }
            next_cap = cfg->repo_cap * 2;
        }
        struct pf_repo_cfg *grown = realloc(cfg->repos, next_cap * sizeof(struct pf_repo_cfg));
        if (grown == NULL) {
            return NULL;
        }
        cfg->repos = grown;
        cfg->repo_cap = next_cap;
    }
    struct pf_repo_cfg *r = &cfg->repos[cfg->repo_count];
    memset(r, 0, sizeof(*r));
    r->name = strdup(name);
    if (r->name == NULL) {
        return NULL;
    }
    ++cfg->repo_count;
    return r;
}

static int pf_run_pacman_conf(const char *conf_path, const char *root_path, const char *extra_arg, struct pf_strlist *out_lines)
{
    int pipefd[2];
    if (pipe(pipefd) != 0) {
        fprintf(stderr, "arch-full-restore: pipe failed: %s\n", strerror(errno));
        return -1;
    }

    pid_t pid = fork();
    if (pid < 0) {
        fprintf(stderr, "arch-full-restore: fork failed: %s\n", strerror(errno));
        close(pipefd[0]);
        close(pipefd[1]);
        return -1;
    }

    if (pid == 0) {
        close(pipefd[0]);
        if (dup2(pipefd[1], STDOUT_FILENO) < 0) {
            _exit(127);
        }
        if (pipefd[1] != STDOUT_FILENO) {
            close(pipefd[1]);
        }

        char *argv[8];
        int argc = 0;
        argv[argc++] = "pacman-conf";
        argv[argc++] = "--config";
        argv[argc++] = (char *)conf_path;
        if (root_path != NULL) {
            argv[argc++] = "--rootdir";
            argv[argc++] = (char *)root_path;
        }
        if (extra_arg != NULL) {
            argv[argc++] = (char *)extra_arg;
        }
        argv[argc] = NULL;
        execvp("pacman-conf", argv);
        _exit(127);
    }

    close(pipefd[1]);
    FILE *fp = fdopen(pipefd[0], "r");
    if (fp == NULL) {
        close(pipefd[0]);
        int st = 0;
        while (waitpid(pid, &st, 0) < 0 && errno == EINTR) { }
        return -1;
    }

    char *line = NULL;
    size_t cap = 0;
    ssize_t nread = 0;
    int parse_err = 0;
    while ((nread = getline(&line, &cap, fp)) != -1) {
        if (nread > 0 && line[nread - 1] == '\n') {
            line[--nread] = '\0';
        }
        if (pf_strlist_push(out_lines, line) != 0) {
            parse_err = -1;
            break;
        }
    }
    if (ferror(fp)) {
        parse_err = -1;
    }
    free(line);
    fclose(fp);

    int status = 0;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) {
            return -1;
        }
    }
    if (parse_err != 0 || !WIFEXITED(status) || WEXITSTATUS(status) != 0) {
        return -1;
    }
    return 0;
}

static char *pf_trim(char *s)
{
    while (*s == ' ' || *s == '\t') {
        ++s;
    }
    size_t len = strlen(s);
    while (len > 0 && (s[len - 1] == ' ' || s[len - 1] == '\t')) {
        s[--len] = '\0';
    }
    return s;
}

/*
    Load pacman configuration via pacman-conf without invoking any shell. Returns 0 on success,
    -1 on config/invocation error, and -2 when XferCommand is configured (pre-change refusal).
*/
static int pf_load_pacman_config(const char *conf_path, const char *root_path, struct pf_pacman_config *cfg)
{
    memset(cfg, 0, sizeof(*cfg));

    struct pf_strlist xfer_lines = {0};
    if (pf_run_pacman_conf(conf_path, root_path, "XferCommand", &xfer_lines) != 0) {
        fprintf(stderr, "arch-full-restore: failed to inspect XferCommand via pacman-conf\n");
        pf_strlist_free(&xfer_lines);
        return -1;
    }
    for (size_t i = 0; i < xfer_lines.count; ++i) {
        char *trimmed = pf_trim(xfer_lines.items[i]);
        if (trimmed[0] != '\0') {
            fprintf(stderr,
                    "arch-full-restore: refused: XferCommand is configured in %s (%s).\n"
                    "  libalpm does not run custom XferCommand downloaders safely; comment out\n"
                    "  XferCommand temporarily so libalpm's built-in downloader runs, then retry.\n",
                    conf_path,
                    trimmed);
            pf_strlist_free(&xfer_lines);
            return -2;
        }
    }
    pf_strlist_free(&xfer_lines);

    struct pf_strlist repo_list = {0};
    if (pf_run_pacman_conf(conf_path, root_path, "--repo-list", &repo_list) != 0) {
        fprintf(stderr, "arch-full-restore: failed to read repository list via pacman-conf\n");
        pf_strlist_free(&repo_list);
        return -1;
    }

    struct pf_strlist dump = {0};
    if (pf_run_pacman_conf(conf_path, root_path, NULL, &dump) != 0) {
        fprintf(stderr, "arch-full-restore: failed to read pacman config via pacman-conf\n");
        pf_strlist_free(&repo_list);
        pf_strlist_free(&dump);
        return -1;
    }

    bool in_options = false;
    struct pf_repo_cfg *cur_repo = NULL;
    int rc = -1;

    for (size_t i = 0; i < dump.count; ++i) {
        char *line = pf_trim(dump.items[i]);
        if (line[0] == '\0') {
            continue;
        }
        size_t len = strlen(line);
        if (line[0] == '[' && line[len - 1] == ']' && len >= 3) {
            line[len - 1] = '\0';
            const char *sec = line + 1;
            if (strcmp(sec, "options") == 0) {
                in_options = true;
                cur_repo = NULL;
            } else {
                in_options = false;
                cur_repo = pf_add_repo_cfg(cfg, sec);
                if (cur_repo == NULL) {
                    goto out;
                }
            }
            continue;
        }

        char *eq = strchr(line, '=');
        const char *key = line;
        const char *val = NULL;
        if (eq != NULL) {
            *eq = '\0';
            key = pf_trim(line);
            val = pf_trim(eq + 1);
        }

        if (in_options) {
            if (strcmp(key, "XferCommand") == 0 && val != NULL && val[0] != '\0') {
                fprintf(stderr, "arch-full-restore: refused: XferCommand is configured in %s\n", conf_path);
                rc = -2;
                goto out;
            } else if (strcmp(key, "RootDir") == 0 && val != NULL) {
                if (pf_replace_strdup(&cfg->rootdir, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "DBPath") == 0 && val != NULL) {
                if (pf_replace_strdup(&cfg->dbpath, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "GPGDir") == 0 && val != NULL) {
                if (pf_replace_strdup(&cfg->gpgdir, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "LogFile") == 0 && val != NULL) {
                if (pf_replace_strdup(&cfg->logfile, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "DownloadUser") == 0 && val != NULL) {
                if (pf_replace_strdup(&cfg->download_user, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "CacheDir") == 0 && val != NULL) {
                if (pf_strlist_push(&cfg->cachedirs, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "HookDir") == 0 && val != NULL) {
                if (pf_strlist_push(&cfg->hookdirs, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "Architecture") == 0 && val != NULL) {
                if (pf_strlist_push(&cfg->arches, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "HoldPkg") == 0 && val != NULL) {
                if (pf_strlist_push(&cfg->holdpkgs, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "IgnorePkg") == 0 && val != NULL) {
                if (pf_strlist_push(&cfg->ignorepkgs, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "IgnoreGroup") == 0 && val != NULL) {
                if (pf_strlist_push(&cfg->ignoregroups, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "NoUpgrade") == 0 && val != NULL) {
                if (pf_strlist_push(&cfg->noupgrades, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "NoExtract") == 0 && val != NULL) {
                if (pf_strlist_push(&cfg->noextracts, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "CheckSpace") == 0) {
                cfg->checkspace = true;
            } else if (strcmp(key, "UseSyslog") == 0) {
                cfg->usesyslog = true;
            } else if (strcmp(key, "DisableDownloadTimeout") == 0) {
                cfg->disable_dl_timeout = true;
            } else if (strcmp(key, "DisableSandbox") == 0) {
                cfg->disable_sandbox_fs = true;
                cfg->disable_sandbox_syscalls = true;
            } else if (strcmp(key, "DisableSandboxFilesystem") == 0) {
                cfg->disable_sandbox_fs = true;
            } else if (strcmp(key, "DisableSandboxSyscalls") == 0) {
                cfg->disable_sandbox_syscalls = true;
            } else if (strcmp(key, "ParallelDownloads") == 0 && val != NULL) {
                errno = 0;
                char *end = NULL;
                unsigned long pd = strtoul(val, &end, 10);
                if (errno == ERANGE || end == val || *end != '\0' || pd == 0 || pd > UINT_MAX) {
                    fprintf(stderr, "arch-full-restore: invalid ParallelDownloads value '%s'\n", val);
                    goto out;
                }
                cfg->has_parallel_downloads = true;
                cfg->parallel_downloads = (unsigned int)pd;
            } else if (strcmp(key, "SigLevel") == 0 && val != NULL) {
                cfg->has_siglevel = true;
                if (pf_parse_siglevel_token(val, &cfg->siglevel) != 0) {
                    fprintf(stderr, "arch-full-restore: unknown SigLevel token '%s'\n", val);
                    goto out;
                }
            } else if (strcmp(key, "LocalFileSigLevel") == 0 && val != NULL) {
                cfg->has_local_siglevel = true;
                if (pf_parse_siglevel_token(val, &cfg->local_siglevel) != 0) {
                    fprintf(stderr, "arch-full-restore: unknown LocalFileSigLevel token '%s'\n", val);
                    goto out;
                }
            } else if (strcmp(key, "RemoteFileSigLevel") == 0 && val != NULL) {
                cfg->has_remote_siglevel = true;
                if (pf_parse_siglevel_token(val, &cfg->remote_siglevel) != 0) {
                    fprintf(stderr, "arch-full-restore: unknown RemoteFileSigLevel token '%s'\n", val);
                    goto out;
                }
            }
        } else if (cur_repo != NULL && val != NULL) {
            if (strcmp(key, "Server") == 0) {
                if (pf_strlist_push(&cur_repo->servers, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "CacheServer") == 0) {
                if (pf_strlist_push(&cur_repo->cache_servers, val) != 0) {
                    goto out;
                }
            } else if (strcmp(key, "SigLevel") == 0) {
                cur_repo->has_siglevel = true;
                if (pf_parse_siglevel_token(val, &cur_repo->siglevel) != 0) {
                    fprintf(stderr, "arch-full-restore: unknown repo SigLevel token '%s'\n", val);
                    goto out;
                }
            } else if (strcmp(key, "Usage") == 0) {
                cur_repo->has_usage = true;
                if (pf_parse_usage_token(val, &cur_repo->usage) != 0) {
                    fprintf(stderr, "arch-full-restore: unknown repo Usage token '%s'\n", val);
                    goto out;
                }
            }
        }
    }

    if (cfg->repo_count != repo_list.count) {
        fprintf(stderr, "arch-full-restore: repository list mismatch between pacman-conf modes\n");
        goto out;
    }
    for (size_t i = 0; i < repo_list.count; ++i) {
        if (strcmp(cfg->repos[i].name, repo_list.items[i]) != 0) {
            fprintf(stderr, "arch-full-restore: repository order mismatch at index %zu\n", i);
            goto out;
        }
    }

    rc = 0;
out:
    pf_strlist_free(&repo_list);
    pf_strlist_free(&dump);
    if (rc != 0) {
        pf_pacman_config_free(cfg);
    }
    return rc;
}

static int pf_join_root_path(char *buf, size_t cap, const char *rootdir, const char *rel)
{
    if (buf == NULL || cap == 0 || rootdir == NULL || rel == NULL) {
        return -1;
    }
    while (*rel == '/') {
        ++rel;
    }
    size_t rlen = strlen(rootdir);
    while (rlen > 1 && rootdir[rlen - 1] == '/') {
        --rlen;
    }
    int n = 0;
    if (rlen == 1 && rootdir[0] == '/') {
        n = snprintf(buf, cap, "/%s", rel);
    } else {
        n = snprintf(buf, cap, "%.*s/%s", (int)rlen, rootdir, rel);
    }
    if (n < 0 || (size_t)n >= cap) {
        return -1;
    }
    return 0;
}

static bool pf_pkg_has_xdata_set(alpm_pkg_t *pkg)
{
    for (alpm_list_t *it = alpm_pkg_get_xdata(pkg); it != NULL; it = it->next) {
        const alpm_pkg_xdata_t *xd = (const alpm_pkg_xdata_t *)it->data;
        if (xd != NULL && xd->name != NULL && strcmp(xd->name, "set") == 0) {
            return true;
        }
    }
    return false;
}

static bool pf_pkg_provides_name(alpm_pkg_t *pkg, const char *target)
{
    for (alpm_list_t *it = alpm_pkg_get_provides(pkg); it != NULL; it = it->next) {
        const alpm_depend_t *dep = (const alpm_depend_t *)it->data;
        if (dep != NULL && dep->name != NULL && strcmp(dep->name, target) == 0) {
            return true;
        }
    }
    return false;
}

static int pf_add_alpm_str_list(alpm_handle_t *handle, int (*setter)(alpm_handle_t *, const char *), const struct pf_strlist *list, const char *opt_name)
{
    for (size_t i = 0; i < list->count; ++i) {
        if (setter(handle, list->items[i]) != 0) {
            fprintf(stderr, "arch-full-restore: failed to add %s '%s': %s\n", opt_name, list->items[i], alpm_strerror(alpm_errno(handle)));
            return -1;
        }
    }
    return 0;
}

static alpm_handle_t *
pf_open_alpm_handle(const struct pf_pacman_config *cfg, const char *opt_root, const char *exclude_repo, bool register_syncdbs, struct pf_cb_state *cb_state)
{
    const char *root = cfg->rootdir != NULL ? cfg->rootdir : (opt_root != NULL ? opt_root : "/");
    char default_dbpath[PF_MAX_PATH];
    const char *dbpath = cfg->dbpath;
    if (dbpath == NULL) {
        if (pf_join_root_path(default_dbpath, sizeof(default_dbpath), root, "var/lib/pacman/") != 0) {
            fprintf(stderr, "arch-full-restore: dbpath exceeds path buffer\n");
            return NULL;
        }
        dbpath = default_dbpath;
    }

    alpm_errno_t err = ALPM_ERR_OK;
    alpm_handle_t *handle = alpm_initialize(root, dbpath, &err);
    if (handle == NULL) {
        fprintf(stderr, "arch-full-restore: alpm_initialize(%s, %s) failed: %s\n", root, dbpath, alpm_strerror(err));
        return NULL;
    }

    if (alpm_option_set_logcb(handle, pf_cb_log, cb_state) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set log callback: %s\n", alpm_strerror(alpm_errno(handle)));
        goto fail;
    }
    if (cb_state != NULL) {
        if (alpm_option_set_eventcb(handle, pf_cb_event, cb_state) != 0) {
            fprintf(stderr, "arch-full-restore: failed to set event callback: %s\n", alpm_strerror(alpm_errno(handle)));
            goto fail;
        }
        if (alpm_option_set_questioncb(handle, pf_cb_question, cb_state) != 0) {
            fprintf(stderr, "arch-full-restore: failed to set question callback: %s\n", alpm_strerror(alpm_errno(handle)));
            goto fail;
        }
        if (alpm_option_set_progresscb(handle, pf_cb_progress, cb_state) != 0) {
            fprintf(stderr, "arch-full-restore: failed to set progress callback: %s\n", alpm_strerror(alpm_errno(handle)));
            goto fail;
        }
        if (alpm_option_set_dlcb(handle, pf_cb_dl, cb_state) != 0) {
            fprintf(stderr, "arch-full-restore: failed to set download callback: %s\n", alpm_strerror(alpm_errno(handle)));
            goto fail;
        }
    }

    if (pf_add_alpm_str_list(handle, alpm_option_add_cachedir, &cfg->cachedirs, "CacheDir") != 0) {
        goto fail;
    }

    /*
        alpm_initialize seeds <root>/usr/share/libalpm/hooks/. Append configured HookDirs after
        it so distribution hooks and /etc/pacman.d/hooks/ both run just like pacman.
    */
    for (size_t i = 0; i < cfg->hookdirs.count; ++i) {
        alpm_list_t *cur = alpm_option_get_hookdirs(handle);
        if (alpm_list_find_str(cur, cfg->hookdirs.items[i]) == NULL) {
            if (alpm_option_add_hookdir(handle, cfg->hookdirs.items[i]) != 0) {
                fprintf(stderr, "arch-full-restore: failed to add HookDir '%s': %s\n", cfg->hookdirs.items[i], alpm_strerror(alpm_errno(handle)));
                goto fail;
            }
        }
    }

    if (cfg->gpgdir != NULL && alpm_option_set_gpgdir(handle, cfg->gpgdir) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set GPGDir '%s': %s\n", cfg->gpgdir, alpm_strerror(alpm_errno(handle)));
        goto fail;
    }
    if (cfg->logfile != NULL && alpm_option_set_logfile(handle, cfg->logfile) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set LogFile '%s': %s\n", cfg->logfile, alpm_strerror(alpm_errno(handle)));
        goto fail;
    }
    if (pf_add_alpm_str_list(handle, alpm_option_add_architecture, &cfg->arches, "Architecture") != 0
        || pf_add_alpm_str_list(handle, alpm_option_add_ignorepkg, &cfg->ignorepkgs, "IgnorePkg") != 0
        || pf_add_alpm_str_list(handle, alpm_option_add_ignoregroup, &cfg->ignoregroups, "IgnoreGroup") != 0
        || pf_add_alpm_str_list(handle, alpm_option_add_noupgrade, &cfg->noupgrades, "NoUpgrade") != 0
        || pf_add_alpm_str_list(handle, alpm_option_add_noextract, &cfg->noextracts, "NoExtract") != 0) {
        goto fail;
    }

    if (alpm_option_set_checkspace(handle, cfg->checkspace ? 1 : 0) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set CheckSpace: %s\n", alpm_strerror(alpm_errno(handle)));
        goto fail;
    }
    if (alpm_option_set_usesyslog(handle, cfg->usesyslog ? 1 : 0) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set UseSyslog: %s\n", alpm_strerror(alpm_errno(handle)));
        goto fail;
    }
    if (alpm_option_set_disable_dl_timeout(handle, cfg->disable_dl_timeout ? 1 : 0) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set DisableDownloadTimeout: %s\n", alpm_strerror(alpm_errno(handle)));
        goto fail;
    }
    if (cfg->has_parallel_downloads && alpm_option_set_parallel_downloads(handle, cfg->parallel_downloads) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set ParallelDownloads: %s\n", alpm_strerror(alpm_errno(handle)));
        goto fail;
    }
    if (cfg->download_user != NULL && alpm_option_set_sandboxuser(handle, cfg->download_user) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set DownloadUser '%s': %s\n", cfg->download_user, alpm_strerror(alpm_errno(handle)));
        goto fail;
    }
    if (cfg->disable_sandbox_fs && alpm_option_set_disable_sandbox_filesystem(handle, 1) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set DisableSandboxFilesystem: %s\n", alpm_strerror(alpm_errno(handle)));
        goto fail;
    }
    if (cfg->disable_sandbox_syscalls && alpm_option_set_disable_sandbox_syscalls(handle, 1) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set DisableSandboxSyscalls: %s\n", alpm_strerror(alpm_errno(handle)));
        goto fail;
    }
    if (cfg->has_siglevel && alpm_option_set_default_siglevel(handle, cfg->siglevel) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set SigLevel: %s\n", alpm_strerror(alpm_errno(handle)));
        goto fail;
    }
    if (alpm_option_set_local_file_siglevel(handle, cfg->has_local_siglevel ? cfg->local_siglevel : ALPM_SIG_USE_DEFAULT) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set LocalFileSigLevel: %s\n", alpm_strerror(alpm_errno(handle)));
        goto fail;
    }
    if (cfg->has_remote_siglevel && alpm_option_set_remote_file_siglevel(handle, cfg->remote_siglevel) != 0) {
        fprintf(stderr, "arch-full-restore: failed to set RemoteFileSigLevel: %s\n", alpm_strerror(alpm_errno(handle)));
        goto fail;
    }

    if (register_syncdbs) {
        for (size_t i = 0; i < cfg->repo_count; ++i) {
            const struct pf_repo_cfg *rc = &cfg->repos[i];
            if (exclude_repo != NULL && strcmp(rc->name, exclude_repo) == 0) {
                continue;
            }
            alpm_db_t *db = alpm_register_syncdb(handle, rc->name, rc->has_siglevel ? rc->siglevel : ALPM_SIG_USE_DEFAULT);
            if (db == NULL) {
                fprintf(stderr, "arch-full-restore: failed to register repo '%s': %s\n", rc->name, alpm_strerror(alpm_errno(handle)));
                goto fail;
            }
            if (alpm_db_set_usage(db, rc->has_usage ? rc->usage : ALPM_DB_USAGE_ALL) != 0) {
                fprintf(stderr, "arch-full-restore: failed to set Usage on '%s': %s\n", rc->name, alpm_strerror(alpm_errno(handle)));
                goto fail;
            }
            for (size_t s = 0; s < rc->servers.count; ++s) {
                if (alpm_db_add_server(db, rc->servers.items[s]) != 0) {
                    fprintf(stderr,
                            "arch-full-restore: failed to add server '%s' to '%s': %s\n",
                            rc->servers.items[s],
                            rc->name,
                            alpm_strerror(alpm_errno(handle)));
                    goto fail;
                }
            }
            for (size_t s = 0; s < rc->cache_servers.count; ++s) {
                if (alpm_db_add_cache_server(db, rc->cache_servers.items[s]) != 0) {
                    fprintf(stderr,
                            "arch-full-restore: failed to add cache server '%s' to '%s': %s\n",
                            rc->cache_servers.items[s],
                            rc->name,
                            alpm_strerror(alpm_errno(handle)));
                    goto fail;
                }
            }
        }
        if (alpm_get_syncdbs(handle) == NULL) {
            fprintf(stderr, "arch-full-restore: no non-full repositories configured\n");
            goto fail;
        }
    }

    return handle;

fail:
    alpm_release(handle);
    return NULL;
}

static alpm_pkg_t *pf_find_first_sync_pkg(alpm_handle_t *handle, const char *name, int required_usage, const char **out_repo);

static int pf_hash_sync_dbs(alpm_handle_t *handle, const struct pf_manifest *manifest, char out_shas[PF_MAX_REPOS][PF_MAX_SHA256], size_t *out_count)
{
    alpm_list_t *dbs = alpm_get_syncdbs(handle);
    size_t db_count = alpm_list_count(dbs);
    if (db_count != manifest->repo_count) {
        fprintf(stderr, "arch-full-restore: snapshot drift: configured non-full repo count %zu != build manifest %zu\n", db_count, manifest->repo_count);
        return -1;
    }

    const char *dbpath = alpm_option_get_dbpath(handle);
    const char *dbext = alpm_option_get_dbext(handle);
    if (dbext == NULL) {
        dbext = ".db";
    }

    size_t idx = 0;
    for (alpm_list_t *it = dbs; it != NULL; it = it->next, ++idx) {
        alpm_db_t *db = (alpm_db_t *)it->data;
        const char *name = alpm_db_get_name(db);
        if (name == NULL || strcmp(name, manifest->repos[idx].name) != 0) {
            fprintf(stderr,
                    "arch-full-restore: repository order mismatch at position %zu: found '%s', built with '%s'\n",
                    idx,
                    name ? name : "(null)",
                    manifest->repos[idx].name);
            return -1;
        }

        char sync_path[PF_MAX_PATH];
        size_t dlen = strlen(dbpath);
        const char *sep = (dlen > 0 && dbpath[dlen - 1] == '/') ? "" : "/";
        int n = snprintf(sync_path, sizeof(sync_path), "%s%ssync/%s%s", dbpath, sep, name, dbext);
        if (n < 0 || (size_t)n >= sizeof(sync_path)) {
            fprintf(stderr, "arch-full-restore: sync database path too long for '%s'\n", name);
            return -1;
        }

        char *sha = alpm_compute_sha256sum(sync_path);
        if (sha == NULL) {
            fprintf(stderr, "arch-full-restore: failed to hash sync database %s\n", sync_path);
            return -1;
        }
        int copy_rc = pf_copy_str(out_shas[idx], PF_MAX_SHA256, sha);
        free(sha);
        if (copy_rc != 0) {
            fprintf(stderr, "arch-full-restore: invalid sync database hash for '%s'\n", name);
            return -1;
        }
    }

    if (out_count != NULL) {
        *out_count = db_count;
    }
    return 0;
}

static int pf_check_sync_snapshots(alpm_handle_t *handle,
                                   const struct pf_manifest *manifest,
                                   bool *out_rotated,
                                   alpm_list_t **out_verified_deps,
                                   char out_live_shas[PF_MAX_REPOS][PF_MAX_SHA256])
{
    char live_shas[PF_MAX_REPOS][PF_MAX_SHA256];
    size_t db_count = 0;
    if (pf_hash_sync_dbs(handle, manifest, live_shas, &db_count) != 0) {
        return -1;
    }

    if (out_live_shas != NULL) {
        for (size_t i = 0; i < db_count; ++i) {
            memcpy(out_live_shas[i], live_shas[i], PF_MAX_SHA256);
        }
    }

    bool any_rotated = false;
    size_t first_rot_idx = 0;
    for (size_t i = 0; i < db_count; ++i) {
        if (strcmp(live_shas[i], manifest->repos[i].sha256) != 0) {
            if (!any_rotated) {
                any_rotated = true;
                first_rot_idx = i;
            }
        }
    }

    if (!any_rotated) {
        if (out_rotated != NULL) {
            *out_rotated = false;
        }
        if (out_verified_deps != NULL) {
            *out_verified_deps = NULL;
        }
        return 0;
    }

    /* Fail closed if the manifest carries no build-dependency closure. */
    if (manifest->dep_count == 0) {
        fprintf(stderr,
                "arch-full-restore: snapshot drift in [%s]: current %s != build %s\n",
                manifest->repos[first_rot_idx].name,
                live_shas[first_rot_idx],
                manifest->repos[first_rot_idx].sha256);
        return -1;
    }

    const char *live_kwin_repo = NULL;
    alpm_pkg_t *live_kwin = pf_find_first_sync_pkg(handle, "kwin", ALPM_DB_USAGE_INSTALL, &live_kwin_repo);
    if (live_kwin == NULL || live_kwin_repo == NULL || strcmp(live_kwin_repo, manifest->kwin_repo) != 0
        || strcmp(alpm_pkg_get_version(live_kwin), manifest->kwin_ver) != 0) {
        fprintf(stderr,
                "arch-full-restore: snapshot drift: live kwin is %s/%s, build manifest recorded %s/%s\n",
                live_kwin_repo ? live_kwin_repo : "(absent)",
                live_kwin ? alpm_pkg_get_version(live_kwin) : "(absent)",
                manifest->kwin_repo,
                manifest->kwin_ver);
        return -1;
    }

    alpm_list_t *verified = NULL;
    for (size_t i = 0; i < manifest->dep_count; ++i) {
        const struct pf_manifest_dep *dep = &manifest->deps[i];
        const char *live_repo = NULL;
        alpm_pkg_t *live = pf_find_first_sync_pkg(handle, dep->name, ALPM_DB_USAGE_INSTALL, &live_repo);
        if (live == NULL || live_repo == NULL || strcmp(live_repo, dep->repo) != 0 || strcmp(alpm_pkg_get_version(live), dep->ver) != 0) {
            fprintf(stderr,
                    "arch-full-restore: snapshot drift in build dependency '%s': live %s/%s != build %s/%s\n",
                    dep->name,
                    live_repo ? live_repo : "(absent)",
                    live ? alpm_pkg_get_version(live) : "(absent)",
                    dep->repo,
                    dep->ver);
            alpm_list_free(verified);
            return -1;
        }
        if (out_verified_deps != NULL) {
            alpm_list_t *next = alpm_list_add(verified, live);
            if (next == NULL) {
                fprintf(stderr, "arch-full-restore: out of memory recording verified build dependencies\n");
                alpm_list_free(verified);
                return -1;
            }
            verified = next;
        }
    }

    if (out_rotated != NULL) {
        *out_rotated = true;
    }
    if (out_verified_deps != NULL) {
        *out_verified_deps = verified;
    }
    return 0;
}

/*
    When any sync DB rotated during Step 1, verify that every direct non-plasma-fusion dependency
    of stock kwin and all seven staged packages is satisfied by the unchanged build-dependency set
    recorded in the manifest. This ensures an incomplete manifest cannot bypass ABI drift checks.
*/
static int
pf_check_rotated_dep_coverage(const struct pf_manifest *manifest, alpm_pkg_t *const staged[PF_SEVEN_COUNT], alpm_pkg_t *kwin_pkg, alpm_list_t *verified_deps)
{
    alpm_pkg_t *roots[1 + PF_SEVEN_COUNT];
    roots[0] = kwin_pkg;
    for (int i = 0; i < PF_SEVEN_COUNT; ++i) {
        roots[1 + i] = staged[i];
    }

    for (size_t r = 0; r < 1 + PF_SEVEN_COUNT; ++r) {
        alpm_pkg_t *pkg = roots[r];
        if (pkg == NULL) {
            fprintf(stderr, "arch-full-restore: internal error: null package in rotated dep coverage check\n");
            return -1;
        }
        const char *owner = alpm_pkg_get_name(pkg);
        for (alpm_list_t *it = alpm_pkg_get_depends(pkg); it != NULL; it = it->next) {
            const alpm_depend_t *dep = (const alpm_depend_t *)it->data;
            if (dep == NULL || dep->name == NULL || pf_find_seven_index(dep->name) >= 0) {
                continue;
            }
            char *depstr = alpm_dep_compute_string(dep);
            if (depstr == NULL) {
                fprintf(stderr, "arch-full-restore: out of memory formatting dependency for '%s'\n", owner ? owner : "(null)");
                return -1;
            }
            alpm_pkg_t *sat = alpm_find_satisfier(verified_deps, depstr);
            if (sat == NULL) {
                fprintf(stderr,
                        "arch-full-restore: snapshot drift: direct dependency '%s' of '%s' is not covered by build manifest dep snapshot\n",
                        depstr,
                        owner ? owner : "(null)");
                free(depstr);
                return -1;
            }
            free(depstr);
        }
    }

    fprintf(stderr,
            "arch-full-restore: note: sync database rotated during build; repository order, kwin (%s/%s), and all %zu build dependencies are unchanged\n",
            manifest->kwin_repo,
            manifest->kwin_ver,
            manifest->dep_count);
    return 0;
}

static int pf_check_post_commit_sync_shas(alpm_handle_t *handle, const struct pf_manifest *manifest, const char expected_shas[PF_MAX_REPOS][PF_MAX_SHA256])
{
    char post_shas[PF_MAX_REPOS][PF_MAX_SHA256];
    size_t db_count = 0;
    if (pf_hash_sync_dbs(handle, manifest, post_shas, &db_count) != 0) {
        return -1;
    }
    for (size_t i = 0; i < db_count; ++i) {
        if (strcmp(post_shas[i], expected_shas[i]) != 0) {
            fprintf(stderr,
                    "arch-full-restore: post-commit snapshot drift in [%s]: current %s != pre-commit %s\n",
                    manifest->repos[i].name,
                    post_shas[i],
                    expected_shas[i]);
            return -1;
        }
    }
    return 0;
}

static void pf_dump_local_state(alpm_handle_t *handle)
{
    if (handle == NULL) {
        return;
    }
    alpm_db_t *localdb = alpm_get_localdb(handle);
    if (localdb == NULL) {
        return;
    }

    fprintf(stderr, "Actual local package database state:\n");
    const char *names[11] = {
        "kwin",
        "kwin-fusion",
        "plasma-fusion-full",
        "plasma-fusion",
        "plasma-fusion-decoration",
        "plasma-fusion-settings",
        "plasma-fusion-navigation",
        "plasma-fusion-quicklook",
        "plasma-fusion-copytext",
        "plasma-fusion-style",
        "plasma-fusion-launcherentry",
    };
    for (size_t i = 0; i < 11; ++i) {
        alpm_pkg_t *p = alpm_db_get_pkg(localdb, names[i]);
        fprintf(stderr, "  %-28s %s\n", names[i], p != NULL ? alpm_pkg_get_version(p) : "(absent)");
    }
    alpm_pkg_t *dbg = alpm_db_get_pkg(localdb, "plasma-fusion-debug");
    if (dbg != NULL) {
        fprintf(stderr, "  %-28s %s\n", "plasma-fusion-debug", alpm_pkg_get_version(dbg));
    }
    for (alpm_list_t *it = alpm_db_get_pkgcache(localdb); it != NULL; it = it->next) {
        alpm_pkg_t *p = (alpm_pkg_t *)it->data;
        if (p != NULL && strcmp(alpm_pkg_get_name(p), "kwin") != 0 && pf_pkg_provides_name(p, "kwin")) {
            fprintf(stderr, "  provider of kwin:            %s %s\n", alpm_pkg_get_name(p), alpm_pkg_get_version(p));
        }
    }
}

static void pf_print_recovery_guidance_state(enum pf_mode mode, bool state_known, bool has_full, bool has_kwin_fusion, bool has_stock_kwin)
{
    const char *rerun = mode == PF_MODE_RESTORE ? "--full-restore" : "uninstall --package-only";
    fprintf(stderr,
            "Recovery notes:\n"
            "  - Do NOT start Plasma while kwin is absent or the transaction is incomplete.\n"
            "  - The full repository section, signing key, and /var/lib/plasma-fusion/full-restore.txt\n"
            "    have been kept intact.\n");
    if (!state_known) {
        fprintf(stderr,
                "  - Could not inspect local package state; inspect /var/log/pacman.log, recover\n"
                "    stock kwin (e.g. sudo pacman -Syu kwin or reinstall stock packages) if kwin was\n"
                "    removed, and re-run install.sh %s from a TTY/SSH session.\n",
                rerun);
    } else if (!has_full && !has_kwin_fusion && !has_stock_kwin) {
        fprintf(stderr,
                "  - Neither plasma-fusion-full nor kwin-fusion remains and stock kwin is absent.\n"
                "  - Inspect /var/log/pacman.log, recover stock kwin (e.g. sudo pacman -Syu kwin or\n"
                "    reinstall stock packages) before starting Plasma, and then re-run\n"
                "    install.sh %s from a TTY/SSH session.\n",
                rerun);
    } else if (!has_full && !has_kwin_fusion && has_stock_kwin) {
        fprintf(stderr,
                "  - Inspect /var/log/pacman.log, resolve the reported error (e.g. fix configuration\n"
                "    or reinstall stock packages), and re-run install.sh %s from a TTY/SSH session.\n",
                rerun);
    } else {
        fprintf(stderr, "  - Resolve the reported error and re-run install.sh %s from a TTY/SSH session.\n", rerun);
    }
}

static void pf_print_recovery_guidance(enum pf_mode mode, alpm_handle_t *inspect)
{
    alpm_db_t *localdb = inspect != NULL ? alpm_get_localdb(inspect) : NULL;
    if (localdb == NULL) {
        pf_print_recovery_guidance_state(mode, false, false, false, false);
        return;
    }
    bool has_full = alpm_db_get_pkg(localdb, "plasma-fusion-full") != NULL;
    bool has_kwin_fusion = alpm_db_get_pkg(localdb, "kwin-fusion") != NULL;
    bool has_stock_kwin = alpm_db_get_pkg(localdb, "kwin") != NULL;
    pf_print_recovery_guidance_state(mode, true, has_full, has_kwin_fusion, has_stock_kwin);
}

static int pf_collect_held_names(alpm_pkg_t *meta, alpm_pkg_t *kwin_fusion, struct pf_strlist *held_names)
{
    if (meta != NULL) {
        for (alpm_list_t *it = alpm_pkg_get_depends(meta); it != NULL; it = it->next) {
            const alpm_depend_t *dep = (const alpm_depend_t *)it->data;
            if (dep == NULL || dep->name == NULL) {
                continue;
            }
            if (strcmp(dep->name, "kwin-fusion") == 0 || pf_find_seven_index(dep->name) >= 0) {
                continue;
            }
            if (pf_strlist_push_unique(held_names, dep->name) != 0) {
                return -1;
            }
        }
        for (alpm_list_t *it = alpm_pkg_get_conflicts(meta); it != NULL; it = it->next) {
            const alpm_depend_t *dep = (const alpm_depend_t *)it->data;
            if (dep == NULL || dep->name == NULL) {
                continue;
            }
            if (strcmp(dep->name, "kwin-fusion") == 0 || strcmp(dep->name, "kwin") == 0 || pf_find_seven_index(dep->name) >= 0) {
                continue;
            }
            if (pf_strlist_push_unique(held_names, dep->name) != 0) {
                return -1;
            }
        }
        return 0;
    }

    if (kwin_fusion != NULL) {
        fprintf(stderr,
                "warning: plasma-fusion-full is absent; reading bounded held Plasma dependencies from "
                "kwin-fusion instead.\n");
        return pf_collect_kwin_fusion_held_deps(alpm_pkg_get_depends(kwin_fusion), held_names);
    }

    return -1;
}

static alpm_pkg_t *pf_find_first_sync_pkg(alpm_handle_t *handle, const char *name, int required_usage, const char **out_repo)
{
    for (alpm_list_t *it = alpm_get_syncdbs(handle); it != NULL; it = it->next) {
        alpm_db_t *db = (alpm_db_t *)it->data;
        int usage = 0;
        if (alpm_db_get_usage(db, &usage) == 0 && (usage & required_usage) == 0) {
            continue;
        }
        alpm_pkg_t *pkg = alpm_db_get_pkg(db, name);
        if (pkg != NULL) {
            if (out_repo != NULL) {
                *out_repo = alpm_db_get_name(db);
            }
            return pkg;
        }
    }
    return NULL;
}

static void pf_report_prepare_error(alpm_handle_t *handle, alpm_list_t *data)
{
    alpm_errno_t err = alpm_errno(handle);
    fprintf(stderr, "arch-full-restore: transaction preparation failed: %s\n", alpm_strerror(err));
    switch (err) {
    case ALPM_ERR_PKG_INVALID_ARCH:
        for (alpm_list_t *it = data; it != NULL; it = it->next) {
            const char *arch = (const char *)it->data;
            fprintf(stderr, "  invalid architecture: %s\n", arch ? arch : "?");
            free(it->data);
        }
        break;
    case ALPM_ERR_UNSATISFIED_DEPS:
        for (alpm_list_t *it = data; it != NULL; it = it->next) {
            alpm_depmissing_t *miss = (alpm_depmissing_t *)it->data;
            if (miss == NULL) {
                continue;
            }
            char *depstr = miss->depend ? alpm_dep_compute_string(miss->depend) : NULL;
            fprintf(stderr,
                    "  unsatisfied dependency: %s requires %s%s%s%s\n",
                    miss->target ? miss->target : "?",
                    depstr ? depstr : "?",
                    miss->causingpkg ? " (blocked by " : "",
                    miss->causingpkg ? miss->causingpkg : "",
                    miss->causingpkg ? ")" : "");
            free(depstr);
            alpm_depmissing_free(miss);
        }
        break;
    case ALPM_ERR_CONFLICTING_DEPS:
        for (alpm_list_t *it = data; it != NULL; it = it->next) {
            alpm_conflict_t *c = (alpm_conflict_t *)it->data;
            if (c == NULL) {
                continue;
            }
            fprintf(stderr,
                    "  conflicting packages: %s and %s\n",
                    c->package1 ? alpm_pkg_get_name(c->package1) : "?",
                    c->package2 ? alpm_pkg_get_name(c->package2) : "?");
            alpm_conflict_free(c);
        }
        break;
    default:
        break;
    }
    alpm_list_free(data);
}

static void pf_report_commit_error(alpm_handle_t *handle, alpm_list_t *data, int commit_rc, int saw_done)
{
    alpm_errno_t err = alpm_errno(handle);
    if (commit_rc != 0) {
        fprintf(stderr, "arch-full-restore: transaction commit failed: %s\n", alpm_strerror(err));
    } else if (!saw_done) {
        fprintf(stderr, "arch-full-restore: transaction did not emit ALPM_EVENT_TRANSACTION_DONE\n");
    }
    if (err == ALPM_ERR_FILE_CONFLICTS) {
        for (alpm_list_t *it = data; it != NULL; it = it->next) {
            alpm_fileconflict_t *fc = (alpm_fileconflict_t *)it->data;
            if (fc == NULL) {
                continue;
            }
            fprintf(stderr,
                    "  file conflict: %s: %s exists in %s\n",
                    fc->target ? fc->target : "?",
                    fc->file ? fc->file : "?",
                    fc->ctarget ? fc->ctarget : "filesystem");
            alpm_fileconflict_free(fc);
        }
    } else if (err == ALPM_ERR_PKG_INVALID || err == ALPM_ERR_PKG_INVALID_CHECKSUM || err == ALPM_ERR_PKG_INVALID_SIG) {
        for (alpm_list_t *it = data; it != NULL; it = it->next) {
            const char *file = (const char *)it->data;
            fprintf(stderr, "  invalid package file: %s\n", file ? file : "?");
            free(it->data);
        }
    }
    alpm_list_free(data);
}

static void pf_dump_post_commit_failure(const struct pf_pacman_config *cfg, const char *opt_root, enum pf_mode mode)
{
    alpm_handle_t *inspect = pf_open_alpm_handle(cfg, opt_root, NULL, false, NULL);
    if (inspect != NULL) {
        pf_dump_local_state(inspect);
    }
    pf_print_recovery_guidance(mode, inspect);
    if (inspect != NULL) {
        alpm_release(inspect);
    }
}

static int pf_verify_post_commit(const struct pf_pacman_config *cfg,
                                 const char *opt_root,
                                 enum pf_mode mode,
                                 const struct pf_manifest *manifest,
                                 const char *expected_kwin_ver,
                                 const struct pf_expected_held *held,
                                 size_t held_count)
{
    alpm_handle_t *fresh = pf_open_alpm_handle(cfg, opt_root, NULL, false, NULL);
    if (fresh == NULL) {
        pf_print_recovery_guidance(mode, NULL);
        return 1;
    }

    int rc = 1;
    alpm_db_t *localdb = alpm_get_localdb(fresh);
    if (localdb == NULL) {
        fprintf(stderr, "arch-full-restore: post-check: cannot open local database\n");
        goto fail_dump;
    }

    alpm_pkg_t *kwin_pkg = alpm_db_get_pkg(localdb, "kwin");
    if (kwin_pkg == NULL || strcmp(alpm_pkg_get_version(kwin_pkg), expected_kwin_ver) != 0) {
        fprintf(stderr,
                "arch-full-restore: post-check failed: local kwin is %s, expected %s\n",
                kwin_pkg ? alpm_pkg_get_version(kwin_pkg) : "(absent)",
                expected_kwin_ver);
        goto fail_dump;
    }

    if (alpm_db_get_pkg(localdb, "kwin-fusion") != NULL) {
        fprintf(stderr, "arch-full-restore: post-check failed: kwin-fusion is still installed\n");
        goto fail_dump;
    }
    if (alpm_db_get_pkg(localdb, "plasma-fusion-full") != NULL) {
        fprintf(stderr, "arch-full-restore: post-check failed: plasma-fusion-full is still installed\n");
        goto fail_dump;
    }

    for (alpm_list_t *it = alpm_db_get_pkgcache(localdb); it != NULL; it = it->next) {
        alpm_pkg_t *p = (alpm_pkg_t *)it->data;
        if (p != NULL && strcmp(alpm_pkg_get_name(p), "kwin") != 0 && pf_pkg_provides_name(p, "kwin")) {
            fprintf(stderr, "arch-full-restore: post-check failed: package '%s' still provides kwin\n", alpm_pkg_get_name(p));
            goto fail_dump;
        }
    }

    const char *root = alpm_option_get_root(fresh);
    char check_path[PF_MAX_PATH];
    if (pf_join_root_path(check_path, sizeof(check_path), root, "usr/share/plasma-fusion/full-profile") != 0) {
        fprintf(stderr, "arch-full-restore: post-check path overflow\n");
        goto fail_dump;
    }
    struct stat st;
    if (lstat(check_path, &st) == 0 || (errno != ENOENT && errno != ENOTDIR)) {
        fprintf(stderr, "arch-full-restore: post-check failed: %s still exists\n", check_path);
        goto fail_dump;
    }

    for (size_t i = 0; i < held_count; ++i) {
        alpm_pkg_t *lp = alpm_db_get_pkg(localdb, held[i].name);
        if (held[i].was_installed) {
            if (lp == NULL || strcmp(alpm_pkg_get_version(lp), held[i].expected_ver) != 0) {
                fprintf(stderr,
                        "arch-full-restore: post-check failed: held package '%s' is %s, expected %s\n",
                        held[i].name,
                        lp ? alpm_pkg_get_version(lp) : "(absent)",
                        held[i].expected_ver);
                goto fail_dump;
            }
        } else if (lp != NULL) {
            fprintf(stderr, "arch-full-restore: post-check failed: absent held package '%s' was installed\n", held[i].name);
            goto fail_dump;
        }
    }

    if (mode == PF_MODE_RESTORE) {
        for (int i = 0; i < PF_SEVEN_COUNT; ++i) {
            const struct pf_manifest_pkg *mp = &manifest->pkgs[i];
            alpm_pkg_t *lp = alpm_db_get_pkg(localdb, mp->name);
            if (lp == NULL || strcmp(alpm_pkg_get_version(lp), mp->ver) != 0) {
                fprintf(stderr,
                        "arch-full-restore: post-check failed: '%s' is %s, expected %s\n",
                        mp->name,
                        lp ? alpm_pkg_get_version(lp) : "(absent)",
                        mp->ver);
                goto fail_dump;
            }
            long rel = 0;
            if (pf_parse_pkgrel_stock(alpm_pkg_get_version(lp), &rel) != 0) {
                fprintf(stderr, "arch-full-restore: post-check failed: '%s' pkgrel is not stock\n", mp->name);
                goto fail_dump;
            }
            if (pf_pkg_has_xdata_set(lp)) {
                fprintf(stderr, "arch-full-restore: post-check failed: '%s' still carries xdata set=\n", mp->name);
                goto fail_dump;
            }
        }

        char want_upstream[PF_MAX_VER];
        if (pf_upstream_version(expected_kwin_ver, want_upstream, sizeof(want_upstream)) != 0) {
            fprintf(stderr, "arch-full-restore: post-check: cannot parse upstream version of %s\n", expected_kwin_ver);
            goto fail_dump;
        }
        if (pf_join_root_path(check_path, sizeof(check_path), root, "usr/share/plasma-fusion/built-against/navigation") != 0) {
            fprintf(stderr, "arch-full-restore: post-check path overflow\n");
            goto fail_dump;
        }
        char err[256];
        if (pf_check_built_against_kwin(check_path, want_upstream, err, sizeof(err)) != 0) {
            fprintf(stderr, "arch-full-restore: post-check failed: %s\n", err);
            goto fail_dump;
        }
    } else {
        for (int i = 0; i < PF_SEVEN_COUNT; ++i) {
            if (alpm_db_get_pkg(localdb, PF_SEVEN_PKGS[i]) != NULL) {
                fprintf(stderr, "arch-full-restore: post-check failed: '%s' is still installed after uninstall\n", PF_SEVEN_PKGS[i]);
                goto fail_dump;
            }
        }
        if (alpm_db_get_pkg(localdb, "plasma-fusion-debug") != NULL) {
            fprintf(stderr, "arch-full-restore: post-check failed: plasma-fusion-debug is still installed\n");
            goto fail_dump;
        }
    }

    rc = 0;
    goto out;

fail_dump:
    pf_dump_local_state(fresh);
    pf_print_recovery_guidance(mode, fresh);
out:
    alpm_release(fresh);
    return rc;
}

static int pf_execute(enum pf_mode mode, const char *conf_path, const char *exclude_repo, const char *opt_root, const struct pf_manifest *manifest)
{
    struct pf_pacman_config cfg;
    int cfg_rc = pf_load_pacman_config(conf_path, opt_root, &cfg);
    if (cfg_rc == -2) {
        return 3;
    }
    if (cfg_rc != 0) {
        return 2;
    }

    struct pf_cb_state cb_state = {0};
    alpm_handle_t *handle = pf_open_alpm_handle(&cfg, opt_root, exclude_repo, true, &cb_state);
    if (handle == NULL) {
        pf_pacman_config_free(&cfg);
        return 1;
    }

    int exit_code = 1;
    bool trans_active = false;
    bool sync_db_rotated = false;
    alpm_list_t *verified_deps = NULL;
    char pre_commit_shas[PF_MAX_REPOS][PF_MAX_SHA256];
    memset(pre_commit_shas, 0, sizeof(pre_commit_shas));
    alpm_pkg_t *staged[PF_SEVEN_COUNT] = {NULL};
    struct pf_strlist held_names = {0};
    struct pf_expected_held *held = NULL;
    char (*held_repo_buf)[PF_MAX_NAME] = NULL;
    char (*held_ver_buf)[PF_MAX_VER] = NULL;
    char expected_kwin_repo[PF_MAX_NAME];
    char expected_kwin_ver[PF_MAX_VER];
    size_t held_count = 0;

    if (alpm_db_update(handle, alpm_get_syncdbs(handle), 0) < 0) {
        fprintf(stderr, "arch-full-restore: failed to synchronize databases: %s\n", alpm_strerror(alpm_errno(handle)));
        goto cleanup;
    }
    if (g_signal_received != 0) {
        fprintf(stderr, "arch-full-restore: interrupted by signal %d during database update\n", (int)g_signal_received);
        goto cleanup;
    }

    if (alpm_trans_init(handle, 0) != 0) {
        fprintf(stderr, "arch-full-restore: alpm_trans_init failed: %s\n", alpm_strerror(alpm_errno(handle)));
        goto cleanup;
    }
    trans_active = true;
    atomic_store_explicit(&g_active_handle, handle, memory_order_release);
    atomic_signal_fence(memory_order_seq_cst);
    if (g_signal_received != 0) {
        fprintf(stderr, "arch-full-restore: interrupted by signal %d initializing transaction\n", (int)g_signal_received);
        goto cleanup;
    }

    if (mode == PF_MODE_RESTORE && pf_check_sync_snapshots(handle, manifest, &sync_db_rotated, &verified_deps, pre_commit_shas) != 0) {
        exit_code = 4;
        goto cleanup;
    }

    alpm_db_t *localdb = alpm_get_localdb(handle);
    if (localdb == NULL) {
        fprintf(stderr, "arch-full-restore: failed to access local database\n");
        goto cleanup;
    }

    alpm_pkg_t *local_meta = alpm_db_get_pkg(localdb, "plasma-fusion-full");
    alpm_pkg_t *local_kwin_fusion = alpm_db_get_pkg(localdb, "kwin-fusion");
    if (local_meta == NULL && local_kwin_fusion == NULL) {
        fprintf(stderr, "arch-full-restore: refused: neither plasma-fusion-full nor kwin-fusion is installed\n");
        exit_code = 3;
        goto cleanup;
    }

    if (mode == PF_MODE_RESTORE) {
        int local_siglevel = alpm_option_get_local_file_siglevel(handle);
        for (int i = 0; i < PF_SEVEN_COUNT; ++i) {
            const struct pf_manifest_pkg *mp = &manifest->pkgs[i];
            if (alpm_pkg_load(handle, mp->path, 1, local_siglevel, &staged[i]) != 0) {
                fprintf(stderr, "arch-full-restore: failed to load %s: %s\n", mp->path, alpm_strerror(alpm_errno(handle)));
                goto cleanup;
            }
            const char *lname = alpm_pkg_get_name(staged[i]);
            const char *lver = alpm_pkg_get_version(staged[i]);
            if (lname == NULL || strcmp(lname, mp->name) != 0) {
                fprintf(stderr, "arch-full-restore: staged archive %s declares pkgname '%s', expected '%s'\n", mp->path, lname ? lname : "(null)", mp->name);
                goto cleanup;
            }
            long stock_rel = 0;
            if (lver == NULL || strcmp(lver, mp->ver) != 0 || pf_parse_pkgrel_stock(lver, &stock_rel) != 0) {
                fprintf(stderr, "arch-full-restore: staged package %s version '%s' is invalid or not stock pkgrel (1..99)\n", mp->name, lver ? lver : "(null)");
                goto cleanup;
            }
            if (pf_pkg_has_xdata_set(staged[i])) {
                fprintf(stderr, "arch-full-restore: staged package %s carries forbidden full-profile xdata set=\n", mp->name);
                goto cleanup;
            }

            alpm_pkg_t *inst = alpm_db_get_pkg(localdb, mp->name);
            if (inst != NULL) {
                const char *inst_ver = alpm_pkg_get_version(inst);
                char staged_pv[PF_MAX_VER];
                char inst_pv[PF_MAX_VER];
                if (pf_strip_pkgrel(lver, staged_pv, sizeof(staged_pv)) != 0 || pf_strip_pkgrel(inst_ver, inst_pv, sizeof(inst_pv)) != 0) {
                    fprintf(stderr, "arch-full-restore: invalid version string for %s\n", mp->name);
                    goto cleanup;
                }
                int cmp = alpm_pkg_vercmp(staged_pv, inst_pv);
                if (cmp < 0) {
                    fprintf(stderr,
                            "arch-full-restore: refused under lock: %s would downgrade pkgver (installed %s, AUR built %s).\n"
                            "  Nothing was changed. Retry --full-restore with a fresh build once AUR matches.\n",
                            mp->name,
                            inst_ver,
                            lver);
                    exit_code = 3;
                    goto cleanup;
                }
                if (cmp == 0) {
                    long inst_rel = 0;
                    if (pf_parse_pkgrel_raw(inst_ver, &inst_rel) != 0 || inst_rel < 101) {
                        fprintf(stderr,
                                "arch-full-restore: refused under lock: installed %s (%s) is not a full-profile build (pkgrel < 101)\n",
                                mp->name,
                                inst_ver);
                        exit_code = 3;
                        goto cleanup;
                    }
                }
            }
            if (alpm_pkg_should_ignore(handle, staged[i]) != 0) {
                fprintf(stderr, "arch-full-restore: refused: staged package '%s' is matched by IgnorePkg/IgnoreGroup\n", mp->name);
                exit_code = 3;
                goto cleanup;
            }
        }
    }

    if (pf_collect_held_names(local_meta, local_kwin_fusion, &held_names) != 0) {
        fprintf(stderr, "arch-full-restore: failed to collect held Plasma member names\n");
        goto cleanup;
    }
    if (held_names.count > 0) {
        held = calloc(held_names.count, sizeof(*held));
        held_repo_buf = calloc(held_names.count, sizeof(*held_repo_buf));
        held_ver_buf = calloc(held_names.count, sizeof(*held_ver_buf));
        if (held == NULL || held_repo_buf == NULL || held_ver_buf == NULL) {
            fprintf(stderr, "arch-full-restore: out of memory allocating held table (%zu members)\n", held_names.count);
            goto cleanup;
        }
    }

    const char *expected_removes[PF_MAX_REMOVES];
    size_t expected_remove_count = 0;
    alpm_pkg_t *remove_pkgs[PF_MAX_REMOVES];

    if (local_meta != NULL) {
        expected_removes[expected_remove_count] = "plasma-fusion-full";
        remove_pkgs[expected_remove_count++] = local_meta;
    }
    if (local_kwin_fusion != NULL) {
        expected_removes[expected_remove_count] = "kwin-fusion";
        remove_pkgs[expected_remove_count++] = local_kwin_fusion;
    }
    if (mode == PF_MODE_UNINSTALL) {
        for (int i = 0; i < PF_SEVEN_COUNT; ++i) {
            alpm_pkg_t *p = alpm_db_get_pkg(localdb, PF_SEVEN_PKGS[i]);
            if (p != NULL) {
                expected_removes[expected_remove_count] = PF_SEVEN_PKGS[i];
                remove_pkgs[expected_remove_count++] = p;
            }
        }
        alpm_pkg_t *dbg = alpm_db_get_pkg(localdb, "plasma-fusion-debug");
        if (dbg != NULL) {
            expected_removes[expected_remove_count] = "plasma-fusion-debug";
            remove_pkgs[expected_remove_count++] = dbg;
        }
    }

    for (size_t i = 0; i < expected_remove_count; ++i) {
        if (pf_name_matches_pattern_list(expected_removes[i], (const char *const *)cfg.holdpkgs.items, cfg.holdpkgs.count)) {
            fprintf(stderr, "arch-full-restore: refused: %s is listed in HoldPkg\n", expected_removes[i]);
            exit_code = 3;
            goto cleanup;
        }
        if (alpm_remove_pkg(handle, remove_pkgs[i]) != 0) {
            fprintf(stderr, "arch-full-restore: failed to queue removal of %s: %s\n", expected_removes[i], alpm_strerror(alpm_errno(handle)));
            goto cleanup;
        }
    }

    const char *kwin_repo_ptr = NULL;
    alpm_pkg_t *kwin_pkg = pf_find_first_sync_pkg(handle, "kwin", ALPM_DB_USAGE_INSTALL, &kwin_repo_ptr);
    if (kwin_pkg == NULL || kwin_repo_ptr == NULL) {
        fprintf(stderr, "arch-full-restore: stock kwin was not found in non-full sync repositories\n");
        goto cleanup;
    }
    if (pf_copy_str(expected_kwin_repo, sizeof(expected_kwin_repo), kwin_repo_ptr) != 0
        || pf_copy_str(expected_kwin_ver, sizeof(expected_kwin_ver), alpm_pkg_get_version(kwin_pkg)) != 0) {
        fprintf(stderr, "arch-full-restore: kwin repo/version exceeds buffer\n");
        goto cleanup;
    }
    alpm_pkg_t *local_kwin = alpm_db_get_pkg(localdb, "kwin");
    if (local_kwin != NULL) {
        const char *local_kwin_ver = alpm_pkg_get_version(local_kwin);
        if (alpm_pkg_vercmp(expected_kwin_ver, local_kwin_ver) < 0) {
            fprintf(stderr, "arch-full-restore: unexpected downgrade of 'kwin' (%s -> %s)\n", local_kwin_ver, expected_kwin_ver);
            exit_code = 3;
            goto cleanup;
        }
    }
    if (mode == PF_MODE_RESTORE && (strcmp(expected_kwin_repo, manifest->kwin_repo) != 0 || strcmp(expected_kwin_ver, manifest->kwin_ver) != 0)) {
        fprintf(stderr,
                "arch-full-restore: snapshot drift: live kwin is %s/%s, build manifest recorded %s/%s\n",
                expected_kwin_repo,
                expected_kwin_ver,
                manifest->kwin_repo,
                manifest->kwin_ver);
        exit_code = 4;
        goto cleanup;
    }
    if (mode == PF_MODE_RESTORE && sync_db_rotated && pf_check_rotated_dep_coverage(manifest, staged, kwin_pkg, verified_deps) != 0) {
        exit_code = 4;
        goto cleanup;
    }
    if (alpm_pkg_should_ignore(handle, kwin_pkg) != 0) {
        fprintf(stderr, "arch-full-restore: refused: stock kwin (%s) is blocked by IgnorePkg/IgnoreGroup\n", expected_kwin_ver);
        exit_code = 3;
        goto cleanup;
    }
    if (alpm_add_pkg(handle, kwin_pkg) != 0) {
        fprintf(stderr, "arch-full-restore: failed to queue stock kwin: %s\n", alpm_strerror(alpm_errno(handle)));
        goto cleanup;
    }

    for (size_t i = 0; i < held_names.count; ++i) {
        const char *hname = held_names.items[i];
        alpm_pkg_t *local_held = alpm_db_get_pkg(localdb, hname);
        if (local_held == NULL) {
            held[held_count++] = (struct pf_expected_held){
                .name = hname,
                .was_installed = false,
                .needs_upgrade = false,
                .expected_repo = NULL,
                .expected_ver = NULL,
            };
            continue;
        }

        const char *hrepo = NULL;
        alpm_pkg_t *sync_held = pf_find_first_sync_pkg(handle, hname, ALPM_DB_USAGE_UPGRADE, &hrepo);
        if (sync_held == NULL || hrepo == NULL) {
            fprintf(stderr, "arch-full-restore: missing sync target for installed held package '%s'\n", hname);
            goto cleanup;
        }
        const char *first_ver = alpm_pkg_get_version(sync_held);
        const char *local_ver = alpm_pkg_get_version(local_held);
        if (pf_copy_str(held_repo_buf[held_count], sizeof(held_repo_buf[held_count]), hrepo) != 0
            || pf_copy_str(held_ver_buf[held_count], sizeof(held_ver_buf[held_count]), first_ver) != 0) {
            fprintf(stderr, "arch-full-restore: held repo/version exceeds buffer for '%s'\n", hname);
            goto cleanup;
        }

        bool needs_upgrade = strcmp(first_ver, local_ver) != 0;
        if (needs_upgrade) {
            if (alpm_pkg_vercmp(first_ver, local_ver) <= 0) {
                fprintf(stderr, "arch-full-restore: refused held downgrade for '%s' (%s -> %s)\n", hname, local_ver, first_ver);
                goto cleanup;
            }
            if (alpm_pkg_should_ignore(handle, sync_held) != 0) {
                fprintf(stderr, "arch-full-restore: refused: held upgrade '%s' is blocked by IgnorePkg/IgnoreGroup\n", hname);
                exit_code = 3;
                goto cleanup;
            }
            if (alpm_add_pkg(handle, sync_held) != 0) {
                fprintf(stderr, "arch-full-restore: failed to queue held upgrade '%s': %s\n", hname, alpm_strerror(alpm_errno(handle)));
                goto cleanup;
            }
        }
        held[held_count] = (struct pf_expected_held){
            .name = hname,
            .was_installed = true,
            .needs_upgrade = needs_upgrade,
            .expected_repo = held_repo_buf[held_count],
            .expected_ver = held_ver_buf[held_count],
        };
        ++held_count;
    }

    if (mode == PF_MODE_RESTORE) {
        for (int i = 0; i < PF_SEVEN_COUNT; ++i) {
            if (alpm_add_pkg(handle, staged[i]) != 0) {
                fprintf(stderr, "arch-full-restore: failed to queue staged package '%s': %s\n", manifest->pkgs[i].name, alpm_strerror(alpm_errno(handle)));
                goto cleanup;
            }
            staged[i] = NULL;
        }
    }

    if (alpm_sync_sysupgrade(handle, 0) != 0) {
        fprintf(stderr, "arch-full-restore: alpm_sync_sysupgrade failed: %s\n", alpm_strerror(alpm_errno(handle)));
        goto cleanup;
    }

    alpm_list_t *prep_data = NULL;
    if (alpm_trans_prepare(handle, &prep_data) != 0) {
        pf_report_prepare_error(handle, prep_data);
        goto cleanup;
    }
    if (cb_state.unexpected_question != 0) {
        fprintf(stderr, "arch-full-restore: aborted due to unexpected libalpm question: %s\n", cb_state.question_desc);
        goto cleanup;
    }

    alpm_list_t *prep_adds = alpm_trans_get_add(handle);
    alpm_list_t *prep_removes = alpm_trans_get_remove(handle);
    size_t add_count = alpm_list_count(prep_adds);
    size_t remove_count = alpm_list_count(prep_removes);

    struct pf_prep_pkg *add_arr = add_count > 0 ? calloc(add_count, sizeof(*add_arr)) : NULL;
    const char **remove_arr = remove_count > 0 ? calloc(remove_count, sizeof(*remove_arr)) : NULL;
    if ((add_count > 0 && add_arr == NULL) || (remove_count > 0 && remove_arr == NULL)) {
        free(add_arr);
        free(remove_arr);
        fprintf(stderr, "arch-full-restore: out of memory preparing verification lists\n");
        goto cleanup;
    }

    size_t idx = 0;
    for (alpm_list_t *it = prep_adds; it != NULL; it = it->next, ++idx) {
        alpm_pkg_t *p = (alpm_pkg_t *)it->data;
        const char *pname = alpm_pkg_get_name(p);
        alpm_db_t *origin_db = alpm_pkg_get_db(p);
        alpm_pkg_t *inst = pname != NULL ? alpm_db_get_pkg(localdb, pname) : NULL;
        add_arr[idx] = (struct pf_prep_pkg){
            .name = pname,
            .version = alpm_pkg_get_version(p),
            .origin = alpm_pkg_get_origin(p),
            .repo_name = origin_db != NULL ? alpm_db_get_name(origin_db) : NULL,
            .filename = alpm_pkg_get_filename(p),
            .installed_version = inst != NULL ? alpm_pkg_get_version(inst) : NULL,
            .has_xdata_set = pf_pkg_has_xdata_set(p),
        };
    }

    idx = 0;
    for (alpm_list_t *it = prep_removes; it != NULL; it = it->next, ++idx) {
        alpm_pkg_t *p = (alpm_pkg_t *)it->data;
        remove_arr[idx] = alpm_pkg_get_name(p);
    }

    char verify_err[512];
    int verify_rc = pf_verify_prepared_lists(mode,
                                             exclude_repo,
                                             expected_kwin_repo,
                                             expected_kwin_ver,
                                             manifest,
                                             held,
                                             held_count,
                                             expected_removes,
                                             expected_remove_count,
                                             (const char *const *)cfg.holdpkgs.items,
                                             cfg.holdpkgs.count,
                                             add_arr,
                                             add_count,
                                             remove_arr,
                                             remove_count,
                                             verify_err,
                                             sizeof(verify_err));
    free(add_arr);
    free(remove_arr);
    if (verify_rc != 0) {
        fprintf(stderr, "arch-full-restore: prepared transaction rejected: %s\n", verify_err);
        goto cleanup;
    }

    if (g_signal_received != 0) {
        fprintf(stderr, "arch-full-restore: interrupted by signal %d before commit\n", (int)g_signal_received);
        goto cleanup;
    }

    cb_state.saw_transaction_done = 0;
    alpm_list_t *commit_data = NULL;
    int commit_rc = alpm_trans_commit(handle, &commit_data);
    if (commit_rc != 0 || cb_state.saw_transaction_done == 0 || g_signal_received != 0) {
        pf_report_commit_error(handle, commit_data, commit_rc, cb_state.saw_transaction_done);
        if (g_signal_received != 0) {
            fprintf(stderr, "arch-full-restore: interrupted by signal %d during commit\n", (int)g_signal_received);
        }
        atomic_store_explicit(&g_active_handle, NULL, memory_order_release);
        atomic_signal_fence(memory_order_seq_cst);
        alpm_trans_release(handle);
        trans_active = false;
        alpm_release(handle);
        handle = NULL;

        fprintf(stderr, "WARNING: releasing a failed transaction does not roll back completed removals.\n");
        pf_dump_post_commit_failure(&cfg, opt_root, mode);
        goto cleanup_done;
    }
    alpm_list_free(commit_data);

    atomic_store_explicit(&g_active_handle, NULL, memory_order_release);
    atomic_signal_fence(memory_order_seq_cst);
    alpm_trans_release(handle);
    trans_active = false;

    if (mode == PF_MODE_RESTORE && pf_check_post_commit_sync_shas(handle, manifest, pre_commit_shas) != 0) {
        fprintf(stderr, "arch-full-restore: post-commit sync snapshot check failed\n");
        alpm_release(handle);
        handle = NULL;
        pf_dump_post_commit_failure(&cfg, opt_root, mode);
        goto cleanup_done;
    }

    alpm_release(handle);
    handle = NULL;

    exit_code = pf_verify_post_commit(&cfg, opt_root, mode, manifest, expected_kwin_ver, held, held_count);

cleanup:
    atomic_store_explicit(&g_active_handle, NULL, memory_order_release);
    atomic_signal_fence(memory_order_seq_cst);
    if (trans_active && handle != NULL) {
        alpm_trans_release(handle);
    }
    for (int i = 0; i < PF_SEVEN_COUNT; ++i) {
        if (staged[i] != NULL) {
            alpm_pkg_free(staged[i]);
        }
    }
    if (handle != NULL) {
        alpm_release(handle);
    }

cleanup_done:
    alpm_list_free(verified_deps);
    free(held);
    free(held_repo_buf);
    free(held_ver_buf);
    pf_strlist_free(&held_names);
    pf_pacman_config_free(&cfg);
    return exit_code;
}

static void pf_usage(FILE *out)
{
    fprintf(out,
            "Usage: pf-arch-restore --mode restore|uninstall --config PATH --exclude-repo SECTION\n"
            "                       [--root PATH] [--manifest PATH]\n");
}

int main(int argc, char **argv)
{
    const char *mode_str = NULL;
    const char *conf_path = NULL;
    const char *exclude_repo = NULL;
    const char *root_path = NULL;
    const char *manifest_path = NULL;

    for (int i = 1; i < argc; ++i) {
        if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
            pf_usage(stdout);
            return 0;
        } else if (strcmp(argv[i], "--mode") == 0) {
            if (i + 1 >= argc || mode_str != NULL) {
                pf_usage(stderr);
                return 2;
            }
            mode_str = argv[++i];
        } else if (strcmp(argv[i], "--config") == 0) {
            if (i + 1 >= argc || conf_path != NULL) {
                pf_usage(stderr);
                return 2;
            }
            conf_path = argv[++i];
        } else if (strcmp(argv[i], "--exclude-repo") == 0) {
            if (i + 1 >= argc || exclude_repo != NULL) {
                pf_usage(stderr);
                return 2;
            }
            exclude_repo = argv[++i];
        } else if (strcmp(argv[i], "--root") == 0) {
            if (i + 1 >= argc || root_path != NULL) {
                pf_usage(stderr);
                return 2;
            }
            root_path = argv[++i];
        } else if (strcmp(argv[i], "--manifest") == 0) {
            if (i + 1 >= argc || manifest_path != NULL) {
                pf_usage(stderr);
                return 2;
            }
            manifest_path = argv[++i];
        } else {
            fprintf(stderr, "arch-full-restore: unknown argument '%s'\n", argv[i]);
            pf_usage(stderr);
            return 2;
        }
    }

    if (mode_str == NULL || conf_path == NULL || conf_path[0] == '\0' || exclude_repo == NULL || exclude_repo[0] == '\0'
        || (root_path != NULL && root_path[0] == '\0')) {
        pf_usage(stderr);
        return 2;
    }

    enum pf_mode mode;
    if (strcmp(mode_str, "restore") == 0) {
        mode = PF_MODE_RESTORE;
        if (manifest_path == NULL || manifest_path[0] == '\0') {
            fprintf(stderr, "arch-full-restore: --manifest is required for --mode restore\n");
            return 2;
        }
    } else if (strcmp(mode_str, "uninstall") == 0) {
        mode = PF_MODE_UNINSTALL;
    } else {
        fprintf(stderr, "arch-full-restore: invalid --mode '%s' (expected restore or uninstall)\n", mode_str);
        return 2;
    }

    if (pf_install_signals() != 0) {
        fprintf(stderr, "arch-full-restore: failed to install signal handlers: %s\n", strerror(errno));
        return 1;
    }

    struct pf_manifest *manifest = NULL;
    if (mode == PF_MODE_RESTORE) {
        manifest = calloc(1, sizeof(*manifest));
        if (manifest == NULL) {
            fprintf(stderr, "arch-full-restore: out of memory\n");
            return 1;
        }
        char err[512];
        if (pf_parse_manifest(manifest_path, manifest, err, sizeof(err)) != 0) {
            fprintf(stderr, "arch-full-restore: invalid manifest: %s\n", err);
            pf_manifest_free(manifest);
            free(manifest);
            return 2;
        }
    }

    int rc = pf_execute(mode, conf_path, exclude_repo, root_path, manifest);
    pf_manifest_free(manifest);
    free(manifest);
    return rc;
}

#endif /* PF_ARCH_RESTORE_TESTING */
