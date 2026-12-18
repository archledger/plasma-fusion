/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#define _POSIX_C_SOURCE 200809L
#define PF_ARCH_RESTORE_TESTING

#include "../arch-full-restore.c"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int g_failures = 0;

#define CHECK(cond)                                                                                                                                            \
    do {                                                                                                                                                       \
        if (!(cond)) {                                                                                                                                         \
            fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);                                                                                    \
            ++g_failures;                                                                                                                                      \
        }                                                                                                                                                      \
    } while (0)

static const char *const k_seven_pkgs[PF_SEVEN_COUNT] = {
    "plasma-fusion",
    "plasma-fusion-decoration",
    "plasma-fusion-settings",
    "plasma-fusion-navigation",
    "plasma-fusion-quicklook",
    "plasma-fusion-copytext",
    "plasma-fusion-style",
    "plasma-fusion-launcherentry",
};

static int write_text_file(const char *path, const char *content)
{
    FILE *fp = fopen(path, "w");
    if (fp == NULL) {
        return -1;
    }
    if (fputs(content, fp) == EOF) {
        fclose(fp);
        return -1;
    }
    if (fclose(fp) != 0) {
        return -1;
    }
    return 0;
}

static void test_pkgrel_and_version_helpers(void)
{
    long rel = -1;
    char buf[64];

    CHECK(pf_parse_pkgrel_stock("0.9.1-1", &rel) == 0);
    CHECK(rel == 1);

    rel = -1;
    CHECK(pf_parse_pkgrel_stock("0.9.1-99", &rel) == 0);
    CHECK(rel == 99);

    rel = -1;
    CHECK(pf_parse_pkgrel_stock("1:6.8.4-42", &rel) == 0);
    CHECK(rel == 42);

    CHECK(pf_parse_pkgrel_stock("0.9.1-100", &rel) != 0);
    CHECK(pf_parse_pkgrel_stock("0.9.1-101", &rel) != 0);
    CHECK(pf_parse_pkgrel_stock("0.9.1-101.1", &rel) != 0);
    CHECK(pf_parse_pkgrel_stock("0.9.1-abc", &rel) != 0);
    CHECK(pf_parse_pkgrel_stock("0.9.1-0", &rel) != 0);
    CHECK(pf_parse_pkgrel_stock("0.9.1-+1", &rel) != 0);
    CHECK(pf_parse_pkgrel_stock("0.9.1", &rel) != 0);
    CHECK(pf_parse_pkgrel_stock("-1", &rel) != 0);
    CHECK(pf_parse_pkgrel_stock("0.9.1-", &rel) != 0);
    CHECK(pf_parse_pkgrel_stock("", &rel) != 0);
    CHECK(pf_parse_pkgrel_stock(NULL, &rel) != 0);

    CHECK(pf_strip_pkgrel("1:6.8.4-1", buf, sizeof(buf)) == 0);
    CHECK(strcmp(buf, "1:6.8.4") == 0);

    CHECK(pf_strip_pkgrel("0.9.1-157", buf, sizeof(buf)) == 0);
    CHECK(strcmp(buf, "0.9.1") == 0);

    CHECK(pf_strip_pkgrel("1:6.8.4-1", buf, 5) != 0);
    CHECK(pf_strip_pkgrel("-1", buf, sizeof(buf)) != 0);
    CHECK(pf_strip_pkgrel("1.0-", buf, sizeof(buf)) != 0);

    CHECK(pf_upstream_version("1:6.8.4-1", buf, sizeof(buf)) == 0);
    CHECK(strcmp(buf, "6.8.4") == 0);

    CHECK(pf_upstream_version("6.8.4.pf1-157", buf, sizeof(buf)) == 0);
    CHECK(strcmp(buf, "6.8.4.pf1") == 0);

    CHECK(pf_upstream_version("6.9.0-1", buf, sizeof(buf)) == 0);
    CHECK(strcmp(buf, "6.9.0") == 0);

    CHECK(pf_upstream_version("6.9.0-1", buf, 4) != 0);
    CHECK(pf_upstream_version(":6.9.0-1", buf, sizeof(buf)) != 0);
}

static void test_manifest_parsing(void)
{
    char dir[] = "/tmp/pf-unit-manifest-XXXXXX";
    CHECK(mkdtemp(dir) != NULL);

    char path[512];
    char err[256];
    struct pf_manifest m;

    const char *sha1 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    const char *sha2 = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210";

    snprintf(path, sizeof(path), "%s/valid.tsv", dir);
    char valid_buf[4096];
    snprintf(valid_buf,
             sizeof(valid_buf),
             "repo\textra-testing\t%s\n"
             "repo\textra\t%s\n"
             "kwin_repo\textra-testing\n"
             "kwin_ver\t6.9.0-1\n"
             "pkg\tplasma-fusion\t0.9.1-1\t/stage/plasma-fusion-0.9.1-1-any.pkg.tar.zst\n"
             "pkg\tplasma-fusion-decoration\t0.9.1-1\t/stage/plasma-fusion-decoration-0.9.1-1-x86_64.pkg.tar.zst\n"
             "pkg\tplasma-fusion-settings\t0.9.1-1\t/stage/plasma-fusion-settings-0.9.1-1-x86_64.pkg.tar.zst\n"
             "pkg\tplasma-fusion-navigation\t0.9.1-1\t/stage/plasma-fusion-navigation-0.9.1-1-x86_64.pkg.tar.zst\n"
             "pkg\tplasma-fusion-quicklook\t0.9.1-1\t/stage/plasma-fusion-quicklook-0.9.1-1-x86_64.pkg.tar.zst\n"
             "pkg\tplasma-fusion-copytext\t0.9.1-1\t/stage/plasma-fusion-copytext-0.9.1-1-x86_64.pkg.tar.zst\n"
             "pkg\tplasma-fusion-style\t0.9.1-1\t/stage/plasma-fusion-style-0.9.1-1-x86_64.pkg.tar.zst\n"
             "pkg\tplasma-fusion-launcherentry\t0.9.1-1\t/stage/plasma-fusion-launcherentry-0.9.1-1-x86_64.pkg.tar.zst\n",
             sha1,
             sha2);
    CHECK(write_text_file(path, valid_buf) == 0);
    CHECK(pf_parse_manifest(path, &m, err, sizeof(err)) == 0);
    CHECK(m.repo_count == 2);
    CHECK(strcmp(m.repos[0].name, "extra-testing") == 0);
    CHECK(strcmp(m.repos[0].sha256, sha1) == 0);
    CHECK(strcmp(m.repos[1].name, "extra") == 0);
    CHECK(strcmp(m.repos[1].sha256, sha2) == 0);
    CHECK(strcmp(m.kwin_repo, "extra-testing") == 0);
    CHECK(strcmp(m.kwin_ver, "6.9.0-1") == 0);
    CHECK(m.dep_count == 0);
    pf_manifest_free(&m);
    unlink(path);

    /* Duplicate pkg rejected */
    snprintf(path, sizeof(path), "%s/dup.tsv", dir);
    snprintf(valid_buf,
             sizeof(valid_buf),
             "repo\textra\t%s\n"
             "kwin_repo\textra\n"
             "kwin_ver\t6.9.0-1\n"
             "pkg\tplasma-fusion\t0.9.1-1\t/stage/a.pkg.tar.zst\n"
             "pkg\tplasma-fusion\t0.9.1-1\t/stage/b.pkg.tar.zst\n"
             "pkg\tplasma-fusion-decoration\t0.9.1-1\t/stage/c.pkg.tar.zst\n"
             "pkg\tplasma-fusion-settings\t0.9.1-1\t/stage/d.pkg.tar.zst\n"
             "pkg\tplasma-fusion-navigation\t0.9.1-1\t/stage/e.pkg.tar.zst\n"
             "pkg\tplasma-fusion-quicklook\t0.9.1-1\t/stage/f.pkg.tar.zst\n"
             "pkg\tplasma-fusion-copytext\t0.9.1-1\t/stage/g.pkg.tar.zst\n"
             "pkg\tplasma-fusion-style\t0.9.1-1\t/stage/h.pkg.tar.zst\n"
             "pkg\tplasma-fusion-launcherentry\t0.9.1-1\t/stage/i.pkg.tar.zst\n",
             sha1);
    CHECK(write_text_file(path, valid_buf) == 0);
    err[0] = '\0';
    int dup_rc = pf_parse_manifest(path, &m, err, sizeof(err));
    CHECK(dup_rc != 0);
    if (dup_rc != 0) {
        CHECK(strstr(err, "duplicate") != NULL);
    }
    unlink(path);

    /* Missing one of the 7 rejected */
    snprintf(path, sizeof(path), "%s/missing.tsv", dir);
    snprintf(valid_buf,
             sizeof(valid_buf),
             "repo\textra\t%s\n"
             "kwin_repo\textra\n"
             "kwin_ver\t6.9.0-1\n"
             "pkg\tplasma-fusion\t0.9.1-1\t/stage/a.pkg.tar.zst\n"
             "pkg\tplasma-fusion-decoration\t0.9.1-1\t/stage/b.pkg.tar.zst\n"
             "pkg\tplasma-fusion-settings\t0.9.1-1\t/stage/c.pkg.tar.zst\n"
             "pkg\tplasma-fusion-navigation\t0.9.1-1\t/stage/d.pkg.tar.zst\n"
             "pkg\tplasma-fusion-quicklook\t0.9.1-1\t/stage/e.pkg.tar.zst\n"
             "pkg\tplasma-fusion-copytext\t0.9.1-1\t/stage/f.pkg.tar.zst\n",
             sha1);
    CHECK(write_text_file(path, valid_buf) == 0);
    CHECK(pf_parse_manifest(path, &m, err, sizeof(err)) != 0);
    unlink(path);

    /* Bad SHA-256 length rejected */
    snprintf(path, sizeof(path), "%s/badsha.tsv", dir);
    snprintf(valid_buf,
             sizeof(valid_buf),
             "repo\textra\t0123456789abcdef\n"
             "kwin_repo\textra\n"
             "kwin_ver\t6.9.0-1\n"
             "pkg\tplasma-fusion\t0.9.1-1\t/stage/a.pkg.tar.zst\n"
             "pkg\tplasma-fusion-decoration\t0.9.1-1\t/stage/b.pkg.tar.zst\n"
             "pkg\tplasma-fusion-settings\t0.9.1-1\t/stage/c.pkg.tar.zst\n"
             "pkg\tplasma-fusion-navigation\t0.9.1-1\t/stage/d.pkg.tar.zst\n"
             "pkg\tplasma-fusion-quicklook\t0.9.1-1\t/stage/e.pkg.tar.zst\n"
             "pkg\tplasma-fusion-copytext\t0.9.1-1\t/stage/f.pkg.tar.zst\n"
             "pkg\tplasma-fusion-style\t0.9.1-1\t/stage/g.pkg.tar.zst\n"
             "pkg\tplasma-fusion-launcherentry\t0.9.1-1\t/stage/h.pkg.tar.zst\n");
    CHECK(write_text_file(path, valid_buf) == 0);
    CHECK(pf_parse_manifest(path, &m, err, sizeof(err)) != 0);
    unlink(path);

    /* Empty repo list rejected */
    snprintf(path, sizeof(path), "%s/norepo.tsv", dir);
    snprintf(valid_buf,
             sizeof(valid_buf),
             "kwin_repo\textra\n"
             "kwin_ver\t6.9.0-1\n"
             "pkg\tplasma-fusion\t0.9.1-1\t/stage/a.pkg.tar.zst\n"
             "pkg\tplasma-fusion-decoration\t0.9.1-1\t/stage/b.pkg.tar.zst\n"
             "pkg\tplasma-fusion-settings\t0.9.1-1\t/stage/c.pkg.tar.zst\n"
             "pkg\tplasma-fusion-navigation\t0.9.1-1\t/stage/d.pkg.tar.zst\n"
             "pkg\tplasma-fusion-quicklook\t0.9.1-1\t/stage/e.pkg.tar.zst\n"
             "pkg\tplasma-fusion-copytext\t0.9.1-1\t/stage/f.pkg.tar.zst\n"
             "pkg\tplasma-fusion-style\t0.9.1-1\t/stage/g.pkg.tar.zst\n"
             "pkg\tplasma-fusion-launcherentry\t0.9.1-1\t/stage/h.pkg.tar.zst\n");
    CHECK(write_text_file(path, valid_buf) == 0);
    CHECK(pf_parse_manifest(path, &m, err, sizeof(err)) != 0);
    unlink(path);

    /* Unknown key rejected */
    snprintf(path, sizeof(path), "%s/unknown.tsv", dir);
    snprintf(valid_buf,
             sizeof(valid_buf),
             "repo\textra\t%s\n"
             "bogus\t123\n"
             "kwin_repo\textra\n"
             "kwin_ver\t6.9.0-1\n"
             "pkg\tplasma-fusion\t0.9.1-1\t/stage/a.pkg.tar.zst\n"
             "pkg\tplasma-fusion-decoration\t0.9.1-1\t/stage/b.pkg.tar.zst\n"
             "pkg\tplasma-fusion-settings\t0.9.1-1\t/stage/c.pkg.tar.zst\n"
             "pkg\tplasma-fusion-navigation\t0.9.1-1\t/stage/d.pkg.tar.zst\n"
             "pkg\tplasma-fusion-quicklook\t0.9.1-1\t/stage/e.pkg.tar.zst\n"
             "pkg\tplasma-fusion-copytext\t0.9.1-1\t/stage/f.pkg.tar.zst\n"
             "pkg\tplasma-fusion-style\t0.9.1-1\t/stage/g.pkg.tar.zst\n"
             "pkg\tplasma-fusion-launcherentry\t0.9.1-1\t/stage/h.pkg.tar.zst\n",
             sha1);
    CHECK(write_text_file(path, valid_buf) == 0);
    CHECK(pf_parse_manifest(path, &m, err, sizeof(err)) != 0);
    unlink(path);

    rmdir(dir);
}

static void test_built_against_navigation(void)
{
    char dir[] = "/tmp/pf-unit-nav-XXXXXX";
    CHECK(mkdtemp(dir) != NULL);

    char path[512];
    char err[256];

    snprintf(path, sizeof(path), "%s/missing", dir);
    CHECK(pf_check_built_against_kwin(path, "6.9.0", err, sizeof(err)) != 0);

    snprintf(path, sizeof(path), "%s/navigation", dir);
    CHECK(write_text_file(path, "kwin=6.9.0\nqt=6.12.1\n") == 0);
    CHECK(pf_check_built_against_kwin(path, "6.9.0", err, sizeof(err)) == 0);
    CHECK(pf_check_built_against_kwin(path, "6.8.4", err, sizeof(err)) != 0);

    CHECK(write_text_file(path, "kwin=6.8.4.pf1\nqt=6.12.1\n") == 0);
    CHECK(pf_check_built_against_kwin(path, "6.9.0", err, sizeof(err)) != 0);
    CHECK(pf_check_built_against_kwin(path, "6.8.4.pf1", err, sizeof(err)) != 0);

    CHECK(write_text_file(path, "qt=6.12.1\n") == 0);
    CHECK(pf_check_built_against_kwin(path, "6.9.0", err, sizeof(err)) != 0);

    CHECK(write_text_file(path, "kwin=6.9.0\nkwin=6.9.0\n") == 0);
    CHECK(pf_check_built_against_kwin(path, "6.9.0", err, sizeof(err)) != 0);

    unlink(path);
    rmdir(dir);
}

static void build_base_restore_fixture(struct pf_manifest *m,
                                       struct pf_expected_held *held,
                                       size_t *held_count,
                                       const char **expected_removes,
                                       size_t *expected_remove_count,
                                       struct pf_prep_pkg *adds,
                                       size_t *add_count,
                                       const char **removes,
                                       size_t *remove_count)
{
    memset(m, 0, sizeof(*m));
    snprintf(m->repos[0].name, sizeof(m->repos[0].name), "extra-testing");
    snprintf(m->repos[1].name, sizeof(m->repos[1].name), "extra");
    m->repo_count = 2;
    snprintf(m->kwin_repo, sizeof(m->kwin_repo), "extra-testing");
    snprintf(m->kwin_ver, sizeof(m->kwin_ver), "6.9.0-1");

    for (size_t i = 0; i < PF_SEVEN_COUNT; ++i) {
        snprintf(m->pkgs[i].name, sizeof(m->pkgs[i].name), "%s", k_seven_pkgs[i]);
        snprintf(m->pkgs[i].ver, sizeof(m->pkgs[i].ver), "0.9.1-1");
        snprintf(m->pkgs[i].path, sizeof(m->pkgs[i].path), "/stage/%s-0.9.1-1.pkg.tar.zst", k_seven_pkgs[i]);
    }

    held[0] = (struct pf_expected_held){
        .name = "plasma-workspace",
        .was_installed = true,
        .needs_upgrade = true,
        .expected_repo = "extra-testing",
        .expected_ver = "6.9.0-1",
    };
    held[1] = (struct pf_expected_held){
        .name = "bluedevil",
        .was_installed = true,
        .needs_upgrade = true,
        .expected_repo = "extra",
        .expected_ver = "1:6.9.0-1",
    };
    held[2] = (struct pf_expected_held){
        .name = "plasma-desktop",
        .was_installed = true,
        .needs_upgrade = false,
        .expected_repo = "extra",
        .expected_ver = "6.8.4-1",
    };
    held[3] = (struct pf_expected_held){
        .name = "plasma-pa",
        .was_installed = false,
        .needs_upgrade = false,
        .expected_repo = "extra",
        .expected_ver = "6.9.0-1",
    };
    *held_count = 4;

    expected_removes[0] = "plasma-fusion-full";
    expected_removes[1] = "kwin-fusion";
    *expected_remove_count = 2;

    removes[0] = "plasma-fusion-full";
    removes[1] = "kwin-fusion";
    *remove_count = 2;

    size_t idx = 0;
    adds[idx++] = (struct pf_prep_pkg){
        .name = "kwin",
        .version = "6.9.0-1",
        .origin = ALPM_PKG_FROM_SYNCDB,
        .repo_name = "extra-testing",
        .filename = NULL,
        .installed_version = NULL,
        .has_xdata_set = false,
    };
    adds[idx++] = (struct pf_prep_pkg){
        .name = "plasma-workspace",
        .version = "6.9.0-1",
        .origin = ALPM_PKG_FROM_SYNCDB,
        .repo_name = "extra-testing",
        .filename = NULL,
        .installed_version = "6.8.4-1",
        .has_xdata_set = false,
    };
    adds[idx++] = (struct pf_prep_pkg){
        .name = "bluedevil",
        .version = "1:6.9.0-1",
        .origin = ALPM_PKG_FROM_SYNCDB,
        .repo_name = "extra",
        .filename = NULL,
        .installed_version = "1:6.8.4-1",
        .has_xdata_set = false,
    };
    for (size_t i = 0; i < PF_SEVEN_COUNT; ++i) {
        adds[idx++] = (struct pf_prep_pkg){
            .name = m->pkgs[i].name,
            .version = m->pkgs[i].ver,
            .origin = ALPM_PKG_FROM_FILE,
            .repo_name = NULL,
            .filename = m->pkgs[i].path,
            .installed_version = "0.9.1-157",
            .has_xdata_set = false,
        };
    }
    adds[idx++] = (struct pf_prep_pkg){
        .name = "foo",
        .version = "2.0-1",
        .origin = ALPM_PKG_FROM_SYNCDB,
        .repo_name = "extra",
        .filename = NULL,
        .installed_version = "1.0-1",
        .has_xdata_set = false,
    };
    *add_count = idx;
}

static void test_verify_prepared_lists(void)
{
    struct pf_manifest m;
    struct pf_expected_held held[8];
    const char *expected_removes[12];
    struct pf_prep_pkg adds[16];
    const char *removes[12];
    size_t held_count = 0;
    size_t expected_remove_count = 0;
    size_t add_count = 0;
    size_t remove_count = 0;
    char err[256];

    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          == 0);

    /* (a) Queued lower-priority kwin (repo extra instead of extra-testing) */
    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    adds[0].repo_name = "extra";
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          != 0);

    /* (b) Wrong kwin version */
    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    adds[0].version = "6.8.9-1";
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          != 0);

    /* (c) Skipped held upgrade */
    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    adds[1] = adds[add_count - 1];
    --add_count;
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          != 0);

    /* (d) Extra removal */
    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    removes[remove_count++] = "unrelated-extra";
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          != 0);

    /* (e) Unexpected non-seven downgrade (foo 2.0-1 -> 1.0-1) */
    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    adds[add_count - 1].version = "1.0-1";
    adds[add_count - 1].installed_version = "2.0-1";
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          != 0);

    /* (f) Staged package with ALPM_PKG_FROM_SYNCDB instead of ALPM_PKG_FROM_FILE */
    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    adds[3].origin = ALPM_PKG_FROM_SYNCDB;
    adds[3].repo_name = "extra";
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          != 0);

    /* (g) Excluded repo origin */
    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    adds[add_count - 1].repo_name = "plasma-fusion-full";
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          != 0);

    /* (h) kwin-fusion or plasma-fusion-full in add list */
    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    adds[add_count++] = (struct pf_prep_pkg){
        .name = "kwin-fusion",
        .version = "6.8.4.pf1-157",
        .origin = ALPM_PKG_FROM_SYNCDB,
        .repo_name = "extra",
    };
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          != 0);

    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    adds[add_count++] = (struct pf_prep_pkg){
        .name = "plasma-fusion-full",
        .version = "0.9.1-157",
        .origin = ALPM_PKG_FROM_SYNCDB,
        .repo_name = "extra",
    };
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          != 0);

    /* (i) Staged package with xdata set=157 or pkgrel >= 101 */
    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    adds[3].has_xdata_set = true;
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          != 0);

    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    snprintf(m.pkgs[3].ver, sizeof(m.pkgs[3].ver), "0.9.1-157");
    adds[3].version = m.pkgs[3].ver;
    err[0] = '\0';
    int rc = pf_verify_prepared_lists(PF_MODE_RESTORE,
                                      "plasma-fusion-full",
                                      "extra-testing",
                                      "6.9.0-1",
                                      &m,
                                      held,
                                      held_count,
                                      expected_removes,
                                      expected_remove_count,
                                      NULL,
                                      0,
                                      adds,
                                      add_count,
                                      removes,
                                      remove_count,
                                      err,
                                      sizeof(err));
    CHECK(rc != 0);
    if (rc != 0) {
        CHECK(strstr(err, "pkgrel") != NULL || strstr(err, "stock") != NULL);
    }

    /* (i2) HoldPkg glob and literal matching block removal */
    const char *hold_glob[] = {"kwin-*"};
    const char *hold_exact[] = {"kwin-fusion"};
    const char *hold_other[] = {"plasma-other-*"};
    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    err[0] = '\0';
    rc = pf_verify_prepared_lists(PF_MODE_RESTORE,
                                  "plasma-fusion-full",
                                  "extra-testing",
                                  "6.9.0-1",
                                  &m,
                                  held,
                                  held_count,
                                  expected_removes,
                                  expected_remove_count,
                                  hold_glob,
                                  1,
                                  adds,
                                  add_count,
                                  removes,
                                  remove_count,
                                  err,
                                  sizeof(err));
    CHECK(rc != 0);
    if (rc != 0) {
        CHECK(strstr(err, "HoldPkg") != NULL);
    }
    err[0] = '\0';
    rc = pf_verify_prepared_lists(PF_MODE_RESTORE,
                                  "plasma-fusion-full",
                                  "extra-testing",
                                  "6.9.0-1",
                                  &m,
                                  held,
                                  held_count,
                                  expected_removes,
                                  expected_remove_count,
                                  hold_exact,
                                  1,
                                  adds,
                                  add_count,
                                  removes,
                                  remove_count,
                                  err,
                                  sizeof(err));
    CHECK(rc != 0);
    if (rc != 0) {
        CHECK(strstr(err, "HoldPkg") != NULL);
    }
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   hold_other,
                                   1,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          == 0);

    /* (i3) Installed stock kwin newer than sync kwin rejected */
    build_base_restore_fixture(&m, held, &held_count, expected_removes, &expected_remove_count, adds, &add_count, removes, &remove_count);
    adds[0].installed_version = "6.9.1-1";
    err[0] = '\0';
    rc = pf_verify_prepared_lists(PF_MODE_RESTORE,
                                  "plasma-fusion-full",
                                  "extra-testing",
                                  "6.9.0-1",
                                  &m,
                                  held,
                                  held_count,
                                  expected_removes,
                                  expected_remove_count,
                                  NULL,
                                  0,
                                  adds,
                                  add_count,
                                  removes,
                                  remove_count,
                                  err,
                                  sizeof(err));
    CHECK(rc != 0);
    if (rc != 0) {
        CHECK(strstr(err, "downgrade") != NULL && strstr(err, "kwin") != NULL);
    }
    adds[0].installed_version = "6.8.4-1";
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   held_count,
                                   expected_removes,
                                   expected_remove_count,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   remove_count,
                                   err,
                                   sizeof(err))
          == 0);

    /* (j) Uninstall mode: valid uninstall succeeds; any plasma-fusion* in add list rejected */
    struct pf_prep_pkg u_adds[5] = {
        {.name = "kwin", .version = "6.9.0-1", .origin = ALPM_PKG_FROM_SYNCDB, .repo_name = "extra-testing"},
        {.name = "plasma-workspace", .version = "6.9.0-1", .origin = ALPM_PKG_FROM_SYNCDB, .repo_name = "extra-testing", .installed_version = "6.8.4-1"},
        {.name = "bluedevil", .version = "1:6.9.0-1", .origin = ALPM_PKG_FROM_SYNCDB, .repo_name = "extra", .installed_version = "1:6.8.4-1"},
        {.name = "foo", .version = "2.0-1", .origin = ALPM_PKG_FROM_SYNCDB, .repo_name = "extra", .installed_version = "1.0-1"},
    };
    const char *u_removes[10] = {
        "plasma-fusion-full",
        "kwin-fusion",
        "plasma-fusion",
        "plasma-fusion-decoration",
        "plasma-fusion-settings",
        "plasma-fusion-navigation",
        "plasma-fusion-quicklook",
        "plasma-fusion-copytext",
        "plasma-fusion-style",
        "plasma-fusion-launcherentry",
    };
    CHECK(pf_verify_prepared_lists(PF_MODE_UNINSTALL,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   NULL,
                                   held,
                                   held_count,
                                   u_removes,
                                   10,
                                   NULL,
                                   0,
                                   u_adds,
                                   4,
                                   u_removes,
                                   10,
                                   err,
                                   sizeof(err))
          == 0);

    u_adds[4] = (struct pf_prep_pkg){
        .name = "plasma-fusion",
        .version = "0.9.1-1",
        .origin = ALPM_PKG_FROM_SYNCDB,
        .repo_name = "extra",
    };
    CHECK(pf_verify_prepared_lists(PF_MODE_UNINSTALL,
                                   "plasma-fusion-full",
                                   "extra-testing",
                                   "6.9.0-1",
                                   NULL,
                                   held,
                                   held_count,
                                   u_removes,
                                   10,
                                   NULL,
                                   0,
                                   u_adds,
                                   5,
                                   u_removes,
                                   10,
                                   err,
                                   sizeof(err))
          != 0);
}

static void test_verify_prepared_lists_large_held(void)
{
    enum {
        N_HELD = 72
    };
    struct pf_manifest m;
    struct pf_expected_held held[N_HELD];
    char held_names[N_HELD][32];
    const char *expected_removes[2];
    const char *removes[2];
    struct pf_prep_pkg adds[1 + PF_SEVEN_COUNT + N_HELD];
    size_t add_count = 0;
    char err[256];

    memset(&m, 0, sizeof(m));
    snprintf(m.repos[0].name, sizeof(m.repos[0].name), "extra");
    m.repo_count = 1;
    snprintf(m.kwin_repo, sizeof(m.kwin_repo), "extra");
    snprintf(m.kwin_ver, sizeof(m.kwin_ver), "6.9.0-1");
    for (size_t i = 0; i < PF_SEVEN_COUNT; ++i) {
        snprintf(m.pkgs[i].name, sizeof(m.pkgs[i].name), "%s", k_seven_pkgs[i]);
        snprintf(m.pkgs[i].ver, sizeof(m.pkgs[i].ver), "0.9.1-1");
        snprintf(m.pkgs[i].path, sizeof(m.pkgs[i].path), "/stage/%s-0.9.1-1.pkg.tar.zst", k_seven_pkgs[i]);
    }

    expected_removes[0] = "plasma-fusion-full";
    expected_removes[1] = "kwin-fusion";
    removes[0] = "plasma-fusion-full";
    removes[1] = "kwin-fusion";

    adds[add_count++] = (struct pf_prep_pkg){
        .name = "kwin",
        .version = "6.9.0-1",
        .origin = ALPM_PKG_FROM_SYNCDB,
        .repo_name = "extra",
    };
    for (size_t i = 0; i < PF_SEVEN_COUNT; ++i) {
        adds[add_count++] = (struct pf_prep_pkg){
            .name = m.pkgs[i].name,
            .version = m.pkgs[i].ver,
            .origin = ALPM_PKG_FROM_FILE,
            .filename = m.pkgs[i].path,
            .installed_version = "0.9.1-157",
        };
    }

    for (size_t i = 0; i < N_HELD; ++i) {
        snprintf(held_names[i], sizeof(held_names[i]), "plasma-held-%02zu", i);
        bool installed = i < 70;
        bool upgrade = i < 66;
        held[i] = (struct pf_expected_held){
            .name = held_names[i],
            .was_installed = installed,
            .needs_upgrade = upgrade,
            .expected_repo = "extra",
            .expected_ver = upgrade ? "6.9.0-1" : "6.8.4-1",
        };
        if (upgrade) {
            adds[add_count++] = (struct pf_prep_pkg){
                .name = held_names[i],
                .version = "6.9.0-1",
                .origin = ALPM_PKG_FROM_SYNCDB,
                .repo_name = "extra",
                .installed_version = "6.8.4-1",
            };
        }
    }

    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   N_HELD,
                                   expected_removes,
                                   2,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   2,
                                   err,
                                   sizeof(err))
          == 0);

    /* Reject skipped upgrade at held index >= 64 (last upgraded member, index 65) */
    --add_count;
    CHECK(pf_verify_prepared_lists(PF_MODE_RESTORE,
                                   "plasma-fusion-full",
                                   "extra",
                                   "6.9.0-1",
                                   &m,
                                   held,
                                   N_HELD,
                                   expected_removes,
                                   2,
                                   NULL,
                                   0,
                                   adds,
                                   add_count,
                                   removes,
                                   2,
                                   err,
                                   sizeof(err))
          != 0);
}

static void test_kwin_fusion_fallback_filter(void)
{
    const char *raw_deps[] = {
        "glibc",
        "mesa",
        "pipewire-session-manager",
        "qt6-base=6.12.1",
        "qt6-declarative>=6.8.0",
        "libinput.so=10-64",
        "kwin-fusion>=6.8.0",
        "kwin>=6.8.0",
        "plasma-fusion>=0.9.1",
        "libplasma>=6.8.0",
        "libplasma<6.8.80",
        "kdecoration>=6.8.0",
        "kdecoration<6.8.80",
    };
    alpm_list_t *deps = NULL;
    for (size_t i = 0; i < sizeof(raw_deps) / sizeof(raw_deps[0]); ++i) {
        alpm_depend_t *dep = alpm_dep_from_string(raw_deps[i]);
        CHECK(dep != NULL);
        deps = alpm_list_add(deps, dep);
    }

    struct pf_strlist out = {0};
    CHECK(pf_collect_kwin_fusion_held_deps(deps, &out) == 0);
    CHECK(out.count == 2);
    if (out.count == 2) {
        CHECK(strcmp(out.items[0], "libplasma") == 0);
        CHECK(strcmp(out.items[1], "kdecoration") == 0);
    }

    pf_strlist_free(&out);
    alpm_list_free_inner(deps, (alpm_list_fn_free)alpm_dep_free);
    alpm_list_free(deps);
}

static void test_siglevel_and_usage_parsing(void)
{
    int lvl = 0;
    CHECK(pf_parse_siglevel_token("PackageRequired", &lvl) == 0);
    CHECK((lvl & ALPM_SIG_PACKAGE) != 0);
    CHECK((lvl & ALPM_SIG_PACKAGE_OPTIONAL) == 0);

    CHECK(pf_parse_siglevel_token("PackageOptional", &lvl) == 0);
    CHECK((lvl & (ALPM_SIG_PACKAGE | ALPM_SIG_PACKAGE_OPTIONAL)) == (ALPM_SIG_PACKAGE | ALPM_SIG_PACKAGE_OPTIONAL));

    CHECK(pf_parse_siglevel_token("PackageTrustAll", &lvl) == 0);
    CHECK((lvl & (ALPM_SIG_PACKAGE_MARGINAL_OK | ALPM_SIG_PACKAGE_UNKNOWN_OK)) == (ALPM_SIG_PACKAGE_MARGINAL_OK | ALPM_SIG_PACKAGE_UNKNOWN_OK));

    CHECK(pf_parse_siglevel_token("PackageTrustedOnly", &lvl) == 0);
    CHECK((lvl & (ALPM_SIG_PACKAGE_MARGINAL_OK | ALPM_SIG_PACKAGE_UNKNOWN_OK)) == 0);

    CHECK(pf_parse_siglevel_token("PackageNever", &lvl) == 0);
    CHECK((lvl & (ALPM_SIG_PACKAGE | ALPM_SIG_PACKAGE_OPTIONAL)) == 0);

    CHECK(pf_parse_siglevel_token("DatabaseRequired", &lvl) == 0);
    CHECK((lvl & ALPM_SIG_DATABASE) != 0);
    CHECK((lvl & ALPM_SIG_DATABASE_OPTIONAL) == 0);

    CHECK(pf_parse_siglevel_token("DatabaseOptional", &lvl) == 0);
    CHECK((lvl & (ALPM_SIG_DATABASE | ALPM_SIG_DATABASE_OPTIONAL)) == (ALPM_SIG_DATABASE | ALPM_SIG_DATABASE_OPTIONAL));

    CHECK(pf_parse_siglevel_token("DatabaseTrustAll", &lvl) == 0);
    CHECK((lvl & (ALPM_SIG_DATABASE_MARGINAL_OK | ALPM_SIG_DATABASE_UNKNOWN_OK)) == (ALPM_SIG_DATABASE_MARGINAL_OK | ALPM_SIG_DATABASE_UNKNOWN_OK));

    CHECK(pf_parse_siglevel_token("DatabaseTrustedOnly", &lvl) == 0);
    CHECK((lvl & (ALPM_SIG_DATABASE_MARGINAL_OK | ALPM_SIG_DATABASE_UNKNOWN_OK)) == 0);

    CHECK(pf_parse_siglevel_token("DatabaseNever", &lvl) == 0);
    CHECK((lvl & (ALPM_SIG_DATABASE | ALPM_SIG_DATABASE_OPTIONAL)) == 0);

    CHECK(pf_parse_siglevel_token("UnknownLevel", &lvl) != 0);

    int usage = 0;
    CHECK(pf_parse_usage_token("Sync", &usage) == 0);
    CHECK(pf_parse_usage_token("Search", &usage) == 0);
    CHECK(usage == (ALPM_DB_USAGE_SYNC | ALPM_DB_USAGE_SEARCH));

    usage = 0;
    CHECK(pf_parse_usage_token("Install", &usage) == 0);
    CHECK(pf_parse_usage_token("Upgrade", &usage) == 0);
    CHECK(usage == (ALPM_DB_USAGE_INSTALL | ALPM_DB_USAGE_UPGRADE));

    usage = 0;
    CHECK(pf_parse_usage_token("All", &usage) == 0);
    CHECK(usage == ALPM_DB_USAGE_ALL);

    CHECK(pf_parse_usage_token("Bogus", &usage) != 0);
}

static void test_manifest_dep_records(void)
{
    char dir[] = "/tmp/pf-unit-deps-XXXXXX";
    CHECK(mkdtemp(dir) != NULL);

    char path[512];
    char err[256];
    struct pf_manifest m;

    const char *sha1 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    const char *sha2 = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210";

    /* Valid manifest with >64 dep entries (exercises dynamic realloc growth) */
    snprintf(path, sizeof(path), "%s/deps-valid.tsv", dir);
    FILE *fp = fopen(path, "w");
    CHECK(fp != NULL);
    if (fp != NULL) {
        fprintf(fp,
                "repo\tcore\t%s\n"
                "repo\textra\t%s\n"
                "kwin_repo\textra\n"
                "kwin_ver\t6.9.0-1\n"
                "pkg\tplasma-fusion\t0.9.1-1\t/stage/a.pkg.tar.zst\n"
                "pkg\tplasma-fusion-decoration\t0.9.1-1\t/stage/b.pkg.tar.zst\n"
                "pkg\tplasma-fusion-settings\t0.9.1-1\t/stage/c.pkg.tar.zst\n"
                "pkg\tplasma-fusion-navigation\t0.9.1-1\t/stage/d.pkg.tar.zst\n"
                "pkg\tplasma-fusion-quicklook\t0.9.1-1\t/stage/e.pkg.tar.zst\n"
                "pkg\tplasma-fusion-copytext\t0.9.1-1\t/stage/f.pkg.tar.zst\n"
                "pkg\tplasma-fusion-style\t0.9.1-1\t/stage/g.pkg.tar.zst\n"
                "pkg\tplasma-fusion-launcherentry\t0.9.1-1\t/stage/h.pkg.tar.zst\n"
                "dep\textra\tkwin\t6.9.0-1\n",
                sha1,
                sha2);
        for (int i = 0; i < 80; ++i) {
            fprintf(fp, "dep\t%s\tlib-dep-%02d\t1:%d.0-1\n", (i % 2 == 0) ? "core" : "extra", i, i + 1);
        }
        CHECK(fclose(fp) == 0);
    }
    err[0] = '\0';
    CHECK(pf_parse_manifest(path, &m, err, sizeof(err)) == 0);
    CHECK(m.dep_count == 81);
    if (m.dep_count == 81) {
        CHECK(strcmp(m.deps[0].repo, "extra") == 0);
        CHECK(strcmp(m.deps[0].name, "kwin") == 0);
        CHECK(strcmp(m.deps[0].ver, "6.9.0-1") == 0);
        CHECK(strcmp(m.deps[80].repo, "extra") == 0);
        CHECK(strcmp(m.deps[80].name, "lib-dep-79") == 0);
        CHECK(strcmp(m.deps[80].ver, "1:80.0-1") == 0);
    }
    pf_manifest_free(&m);
    unlink(path);

    /* Duplicate dep pkgname rejected (and frees partial deps without leaking) */
    snprintf(path, sizeof(path), "%s/deps-dup.tsv", dir);
    char buf[4096];
    snprintf(buf,
             sizeof(buf),
             "repo\textra\t%s\n"
             "kwin_repo\textra\n"
             "kwin_ver\t6.9.0-1\n"
             "pkg\tplasma-fusion\t0.9.1-1\t/stage/a.pkg.tar.zst\n"
             "pkg\tplasma-fusion-decoration\t0.9.1-1\t/stage/b.pkg.tar.zst\n"
             "pkg\tplasma-fusion-settings\t0.9.1-1\t/stage/c.pkg.tar.zst\n"
             "pkg\tplasma-fusion-navigation\t0.9.1-1\t/stage/d.pkg.tar.zst\n"
             "pkg\tplasma-fusion-quicklook\t0.9.1-1\t/stage/e.pkg.tar.zst\n"
             "pkg\tplasma-fusion-copytext\t0.9.1-1\t/stage/f.pkg.tar.zst\n"
             "pkg\tplasma-fusion-style\t0.9.1-1\t/stage/g.pkg.tar.zst\n"
             "pkg\tplasma-fusion-launcherentry\t0.9.1-1\t/stage/h.pkg.tar.zst\n"
             "dep\textra\tqt6-base\t6.12.1-2\n"
             "dep\textra\tqt6-base\t6.12.1-3\n",
             sha1);
    CHECK(write_text_file(path, buf) == 0);
    err[0] = '\0';
    CHECK(pf_parse_manifest(path, &m, err, sizeof(err)) != 0);
    CHECK(strstr(err, "duplicates dep") != NULL);
    CHECK(m.deps == NULL && m.dep_count == 0);
    unlink(path);

    /* Dep naming repo not in repo list rejected */
    snprintf(path, sizeof(path), "%s/deps-badrepo.tsv", dir);
    snprintf(buf,
             sizeof(buf),
             "repo\textra\t%s\n"
             "kwin_repo\textra\n"
             "kwin_ver\t6.9.0-1\n"
             "pkg\tplasma-fusion\t0.9.1-1\t/stage/a.pkg.tar.zst\n"
             "pkg\tplasma-fusion-decoration\t0.9.1-1\t/stage/b.pkg.tar.zst\n"
             "pkg\tplasma-fusion-settings\t0.9.1-1\t/stage/c.pkg.tar.zst\n"
             "pkg\tplasma-fusion-navigation\t0.9.1-1\t/stage/d.pkg.tar.zst\n"
             "pkg\tplasma-fusion-quicklook\t0.9.1-1\t/stage/e.pkg.tar.zst\n"
             "pkg\tplasma-fusion-copytext\t0.9.1-1\t/stage/f.pkg.tar.zst\n"
             "pkg\tplasma-fusion-style\t0.9.1-1\t/stage/g.pkg.tar.zst\n"
             "pkg\tplasma-fusion-launcherentry\t0.9.1-1\t/stage/h.pkg.tar.zst\n"
             "dep\tcore\tglibc\t2.41-1\n",
             sha1);
    CHECK(write_text_file(path, buf) == 0);
    err[0] = '\0';
    CHECK(pf_parse_manifest(path, &m, err, sizeof(err)) != 0);
    CHECK(strstr(err, "not in repo list") != NULL);
    CHECK(m.deps == NULL && m.dep_count == 0);
    unlink(path);

    /* Malformed dep column count / slash in repo rejected */
    snprintf(path, sizeof(path), "%s/deps-badfmt.tsv", dir);
    snprintf(buf,
             sizeof(buf),
             "repo\textra\t%s\n"
             "kwin_repo\textra\n"
             "kwin_ver\t6.9.0-1\n"
             "pkg\tplasma-fusion\t0.9.1-1\t/stage/a.pkg.tar.zst\n"
             "pkg\tplasma-fusion-decoration\t0.9.1-1\t/stage/b.pkg.tar.zst\n"
             "pkg\tplasma-fusion-settings\t0.9.1-1\t/stage/c.pkg.tar.zst\n"
             "pkg\tplasma-fusion-navigation\t0.9.1-1\t/stage/d.pkg.tar.zst\n"
             "pkg\tplasma-fusion-quicklook\t0.9.1-1\t/stage/e.pkg.tar.zst\n"
             "pkg\tplasma-fusion-copytext\t0.9.1-1\t/stage/f.pkg.tar.zst\n"
             "pkg\tplasma-fusion-style\t0.9.1-1\t/stage/g.pkg.tar.zst\n"
             "pkg\tplasma-fusion-launcherentry\t0.9.1-1\t/stage/h.pkg.tar.zst\n"
             "dep\textra/bad\tkwin\t6.9.0-1\n",
             sha1);
    CHECK(write_text_file(path, buf) == 0);
    CHECK(pf_parse_manifest(path, &m, err, sizeof(err)) != 0);
    CHECK(m.deps == NULL && m.dep_count == 0);
    unlink(path);

    rmdir(dir);
}

int main(void)
{
    test_pkgrel_and_version_helpers();
    test_manifest_parsing();
    test_manifest_dep_records();
    test_built_against_navigation();
    test_verify_prepared_lists();
    test_verify_prepared_lists_large_held();
    test_kwin_fusion_fallback_filter();
    test_siglevel_and_usage_parsing();

    if (g_failures > 0) {
        fprintf(stderr, "arch-full-restore-unit: %d failure(s)\n", g_failures);
        return 1;
    }
    printf("arch-full-restore-unit: ok (8 suites)\n");
    return 0;
}
