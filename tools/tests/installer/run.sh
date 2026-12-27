#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Tests of scripts/install.sh without changing the machine: fake os-release files, fake package
# managers that only log their calls, and a fake release (file://) whose SHA256SUMS is signed with a
# throwaway key. Every case runs under dash and bash (and busybox sh when podman can run it).
#
#   tools/tests/installer/run.sh [SCRATCH_DIR]
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
INSTALLER=$ROOT/scripts/install.sh
BASE=$(realpath -m "${1:-$ROOT/build/installer-tests}")
rm -rf "$BASE" && mkdir -p "$BASE"
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }

# ---------- isolated host-utility PATH ----------
# Offline installer tests must never resolve host-installed AUR helpers (yay, paru, ...), package
# managers, privilege/system mutators, compilers, or plasma-fusion from /usr/bin:/bin. Build a
# directory containing only explicitly allowlisted POSIX/core utilities; everything else exists in a
# case only when listed in run()'s fake-tool arguments.
sh_quote() { # STR: single-quoted for POSIX sh
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}
# Strip empty PATH segments (':', '::', leading/trailing ':') so POSIX PATH lookup never resolves
# $PWD ('.'); when ALLOW_RELATIVE=0 (DEFAULT_HOST_PATH), drop relative entries too.
sanitize_path() { # SEARCH_PATH [ALLOW_RELATIVE(0|1)]
  local rest=$1 allow_rel=${2:-0} out='' seg
  while [ -n "$rest" ]; do
    case $rest in
      *:*) seg=${rest%%:*}; rest=${rest#*:} ;;
      *) seg=$rest; rest='' ;;
    esac
    [ -n "$seg" ] || continue
    case $seg in
      /*) ;;
      *)
        [ "$allow_rel" = 1 ] || continue
        seg=$PWD/$seg ;;
    esac
    out=${out:+$out:}$seg
  done
  printf '%s\n' "$out"
}
DEFAULT_HOST_PATH=$(sanitize_path "/usr/bin:/bin${PATH:+:$PATH}" 0)
resolve_host_bin() { # NAME
  local p
  [ -n "$DEFAULT_HOST_PATH" ] && p=$(PATH="$DEFAULT_HOST_PATH" type -P "$1" 2>/dev/null) || {
    echo "FAIL installer test harness requires '$1' on PATH" >&2
    return 1
  }
  printf '%s\n' "$p"
}
SETSID=$(resolve_host_bin setsid) || exit 1
REAL_GPG=$(resolve_host_bin gpg) || exit 1
REAL_ID=$(resolve_host_bin id) || exit 1
REAL_CURL=$(resolve_host_bin curl) || exit 1
REAL_GPG_Q=$(sh_quote "$REAL_GPG")
REAL_ID_Q=$(sh_quote "$REAL_ID")
REAL_CURL_Q=$(sh_quote "$REAL_CURL")

SAFE_REQUIRED_UTILS=(
  sh awk basename cat chmod chown cp curl cut dirname env false find gpg grep gzip head ln ls
  mkdir mktemp mv paste printf rm sed sha256sum sleep sort stat tail tar tee test touch tr true
  uname wc
)
SAFE_OPTIONAL_UTILS=(bsdtar date echo nproc realpath '[')
build_safe_bin() { # DEST SEARCH_PATH STRICT(1|0)
  local dest=$1 search strict=${3:-1} u p
  search=$(sanitize_path "$2" 1)
  rm -rf "$dest" && mkdir -p "$dest"
  if [ -z "$search" ]; then
    if [ "$strict" = 1 ]; then
      echo "FAIL installer test harness requires a non-empty host PATH" >&2
      exit 1
    fi
    return 0
  fi
  for u in "${SAFE_REQUIRED_UTILS[@]}"; do
    if p=$(PATH="$search" type -P "$u" 2>/dev/null); then
      ln -s -- "$p" "$dest/$u"
    elif [ "$strict" = 1 ]; then
      echo "FAIL installer test harness requires '$u' in $search" >&2
      exit 1
    fi
  done
  for u in "${SAFE_OPTIONAL_UTILS[@]}"; do
    if p=$(PATH="$search" type -P "$u" 2>/dev/null); then
      ln -s -- "$p" "$dest/$u"
    fi
  done
}
INIT_FAKE_PATH_TAIL=${FAKE_PATH_TAIL:-}
SAFE_BIN=$BASE/safe-bin
build_safe_bin "$SAFE_BIN" "${INIT_FAKE_PATH_TAIL:-$DEFAULT_HOST_PATH}" 1

# ---------- fakes ----------
LIB=$BASE/lib
mkdir -p "$LIB"
fake() { # NAME BODY: a fake command in the library
  printf '#!/bin/sh\n%s\n' "$2" >"$LIB/$1"
  chmod +x "$LIB/$1"
}
# Each logs "name args" to $FAKE_LOG.
LOGLINE='printf "%s\n" "$(basename "$0") $*" >>"$FAKE_LOG"'
# Package versions come from FAKE_VERSIONS: "name=version ..." (upstream versions).
LOOKUP='v=; for kv in $FAKE_VERSIONS; do [ "${kv%%=*}" = "$1" ] && v=${kv#*=}; done'
fake rpm "$LOGLINE
case \$1 in
  -E) [ -n \"\${FAKE_FEDORA:-}\" ] && echo \"\$FAKE_FEDORA\" || echo %fedora; exit 0 ;;
  -q) fmt=\$3; shift 3
      set -- \"\$1\"; $LOOKUP
      # FAKE_KWIN_FULL: the KWin set once the metapackage is installed (a switch that changes
      # KWin's version); FAKE_KWIN_STOCK: the KWin set once distro-sync has run (a restore to
      # another version than the fork's). Both whole versions, as a leading + marks above.
      case \$1 in kwin | kwin-common | kwin-libs)
        if [ -n \"\${FAKE_KWIN_STOCK:-}\" ] && [ -e \"\$FAKE_BIN/distro-synced\" ]; then v=+\$FAKE_KWIN_STOCK
        elif [ -n \"\${FAKE_KWIN_FULL:-}\" ] && [ -e \"\$FAKE_BIN/full-installed\" ]; then v=+\$FAKE_KWIN_FULL
        fi ;;
      esac
      [ -n \"\$v\" ] || { echo \"package \$1 is not installed\"; exit 1; }
      # A leading + marks a value that is a whole version already (the fork's kwin
      # 6.8.2-3.fc44.pf3, in the --full cases); as real rpm does, the pf distag lives in the
      # release: VERSION answers the part before the first dash, EVR/RELEASE the whole
      # string, and dnf's distro-sync drops the .pfN distag back.
      literal=
      case \$v in
        +*) literal=1; v=\${v#+}
            [ -z \"\${FAKE_NO_SYNC:-}\" ] && [ -e \"\$FAKE_BIN/distro-synced\" ] && v=\${v%.pf*} ;;
      esac
      if [ -n \"\$literal\" ]; then
        case \$fmt in *RELEASE* | *EVR*) echo \"\$v\" ;; *) echo \"\${v%%-*}\" ;; esac
      else case \$fmt in *RELEASE* | *EVR*) echo \"\$v-1.fc44\" ;; *) echo \"\$v\" ;; esac
      fi ;;
esac"
# pacman -Q NAME and -Qq NAME: as pacman's local query, a NAME that no installed package carries
# resolves to the one that provides it (FAKE_PROVIDES "name=provider ...": kwin-fusion provides
# kwin). A leading + marks a whole version (kwin-fusion=+6.8.4.pf1-157), as for rpm above;
# otherwise the fake adds an epoch and a pkgrel. When FAKE_BIN/restored-versions exists, its
# contents override FAKE_VERSIONS (simulating post-commit stock state for Step 5 checks). Anything
# else only logs, and exits with FAKE_PACMAN_RC (a transaction that stops).
fake pacman "$LOGLINE
if [ -n \"\${FAKE_PACMAN_SY_LOG_CONF:-}\" ] && [ \"\$1\" = --config ] && [ -r \"\$2\" ]; then
  awk '/^CacheDir[[:space:]]*=/ { sub(/^CacheDir[[:space:]]*=[[:space:]]*/, \"\"); print \"chroot-cachedir \" \$0 }' \"\$2\" >>\"\$FAKE_LOG\"
  exit 1
fi
if [ -n \"\${FAKE_CHROOT_BOOTSTRAP:-}\" ]; then
  _dbp= _act= _arg= _prev=
  for _tok in \"\$@\"; do
    case \$_prev in
      --dbpath) _dbp=\$_tok; _prev=; continue ;;
      --config | --root) _prev=; continue ;;
    esac
    case \$_tok in
      --config | --root | --dbpath) _prev=\$_tok ;;
      -Sy | -Si | -Q | -Qq) _act=\$_tok ;;
      *) _arg=\$_tok ;;
    esac
  done
  if [ -n \"\$_dbp\" ]; then
    case \$_act in
      -Sy)
        mkdir -p \"\$_dbp/sync\"
        : >\"\$_dbp/sync/core.db\"
        : >\"\$_dbp/sync/extra.db\"
        : >\"\$_dbp/sync/multilib.db\"
        exit 0 ;;
      -Si)
        case \$_arg in */kwin) echo 'Version : 6.9.0-1' ;; esac
        exit 0 ;;
      -Qq)
        if [ \"\$_arg\" = kwin ]; then echo kwin; exit 0; fi ;;
      -Q)
        if [ \"\$_arg\" = kwin ]; then echo 'kwin 6.9.0-1'; exit 0; fi ;;
    esac
  fi
fi
case \$1 in -Q | -Qq) q=\$1 ;; *) exit \${FAKE_PACMAN_RC:-0} ;; esac
vers=\${FAKE_VERSIONS:-}
[ ! -f \"\$FAKE_BIN/restored-versions\" ] || vers=\$(cat \"\$FAKE_BIN/restored-versions\")
prov=\${FAKE_PROVIDES:-}
[ ! -f \"\$FAKE_BIN/restored-provides\" ] || prov=\$(cat \"\$FAKE_BIN/restored-provides\")
set -- \"\$2\"; v=; for kv in \$vers; do [ \"\${kv%%=*}\" = \"\$1\" ] && v=\${kv#*=}; done
if [ -z \"\$v\" ]; then
  for p in \$prov; do [ \"\${p%%=*}\" = \"\$1\" ] && { set -- \"\${p#*=}\"; break; }; done
  v=; for kv in \$vers; do [ \"\${kv%%=*}\" = \"\$1\" ] && v=\${kv#*=}; done
fi
[ -n \"\$v\" ] || { echo \"error: package '\$1' was not found\" >&2; exit 1; }
[ \"\$q\" = -Qq ] && { echo \"\$1\"; exit 0; }
case \$v in +*) echo \"\$1 \${v#+}\" ;; *) echo \"\$1 1:\$v-1\" ;; esac"
fake pacman-conf 'conf=${FAKE_ROOT:-}/etc/pacman.conf rootdir=${FAKE_ROOT:-} mode="" sec="" dir=""
while [ $# -gt 0 ]; do
  case $1 in
    --config) conf=$2; shift ;;
    --rootdir) rootdir=$2; shift ;;
    --repo-list) mode=repo_list ;;
    -r) sec=$2; shift ;;
    *) dir=$1 ;;
  esac
  shift
done
[ -r "$conf" ] || exit 1
if [ "$mode" = repo_list ]; then
  if [ -n "${FAKE_REPO_LIST_BAD:-}" ] && [ "${conf##*/}" = pacman.conf.after ]; then
    printf "unexpected-repo\ncore\nextra\n"
    exit 0
  fi
  awk "/^[[:space:]]*\\[[^][]+\\][[:space:]]*\$/ {
    s=\$0; gsub(/^[[:space:]]*\\[|\\][[:space:]]*\$/, \"\", s)
    if (s != \"options\") print s
  }" "$conf"
  exit 0
fi
if [ -n "$sec" ]; then
  awk -v target="$sec" -v key="$dir" "
    /^[[:space:]]*\\[[^][]+\\][[:space:]]*\$/ {
      s=\$0; gsub(/^[[:space:]]*\\[|\\][[:space:]]*\$/, \"\", s)
      on=(s == target); next
    }
    on && /^[[:space:]]*[A-Za-z0-9_]+[[:space:]]*=/ {
      line=\$0; sub(/#.*\$/, \"\", line)
      k=line; sub(/[[:space:]]*=.*\$/, \"\", k); gsub(/^[[:space:]]+|[[:space:]]+\$/, \"\", k)
      v=line; sub(/^[^=]*=[[:space:]]*/, \"\", v); gsub(/[[:space:]]+\$/, \"\", v)
      if (k == key) print v
    }
  " "$conf"
  exit 0
fi
if [ -n "$dir" ]; then
  if [ "${FAKE_PACMAN_CONF_FAIL_KEY:-}" = "$dir" ]; then
    exit 1
  fi
  val=$(awk -v key="$dir" "
    /^[[:space:]]*\\[[^][]+\\][[:space:]]*\$/ {
      s=\$0; gsub(/^[[:space:]]*\\[|\\][[:space:]]*\$/, \"\", s)
      on=(s == \"options\"); next
    }
    on {
      line=\$0; sub(/#.*\$/, \"\", line)
      gsub(/^[[:space:]]+|[[:space:]]+\$/, \"\", line)
      if (line == key) { print key; next }
      k=line; sub(/[[:space:]]*=.*\$/, \"\", k); gsub(/[[:space:]]+\$/, \"\", k)
      if (k == key && index(line, \"=\") > 0) {
        v=line; sub(/^[^=]*=[[:space:]]*/, \"\", v); gsub(/[[:space:]]+\$/, \"\", v); print v
      }
    }
  " "$conf")
  if [ -n "$val" ]; then printf "%s\n" "$val"
  elif [ "$dir" = DBPath ]; then printf "%s/var/lib/pacman/\n" "${rootdir%/}"
  elif [ "$dir" = GPGDir ]; then printf "%s/etc/pacman.d/gnupg/\n" "${rootdir%/}"
  fi
  exit 0
fi
awk "
  /^[[:space:]]*#/ || /^[[:space:]]*\$/ { next }
  /^[[:space:]]*\\[[^][]+\\][[:space:]]*\$/ {
    s=\$0; gsub(/^[[:space:]]*\\[|\\][[:space:]]*\$/, \"\", s); print \"[\" s \"]\"; next
  }
  {
    line=\$0; sub(/#.*\$/, \"\", line); gsub(/^[[:space:]]+|[[:space:]]+\$/, \"\", line)
    if (line != \"\") print line
  }
" "$conf"'
fake pacman-key "$LOGLINE
if [ -n \"\${FAKE_GPGDIR:-}\" ] && [ \"\${FAKE_PACMAN_KEY_RC:-0}\" = 0 ]; then
  prev=
  for a in \"\$@\"; do
    if [ \"\$prev\" = --delete ]; then
      gpg --homedir \"\$FAKE_GPGDIR\" --batch --yes --delete-keys \"\$a\" >/dev/null 2>&1 || true
    fi
    prev=\$a
  done
fi
exit \${FAKE_PACMAN_KEY_RC:-0}"
fake vercmp 'e1=0 e2=0 v1=$1 v2=$2
case $v1 in *:*) e1=${v1%%:*} v1=${v1#*:} ;; esac
case $v2 in *:*) e2=${v2%%:*} v2=${v2#*:} ;; esac
if [ "$e1" -lt "$e2" ]; then echo -1; exit 0; fi
if [ "$e1" -gt "$e2" ]; then echo 1; exit 0; fi
if [ "$v1" = "$v2" ]; then echo 0; exit 0; fi
lo=$(printf "%s\n%s\n" "$v1" "$v2" | sort -V | head -n 1)
if [ "$lo" = "$v1" ]; then echo -1; else echo 1; fi'
fake chroot 'if [ -n "${FAKE_CHROOT_LOG:-}" ]; then
  printf "%s\n" "$(basename "$0") $*" >>"$FAKE_LOG"
  case " $* " in
    *" id -u builder "*) echo 1000; exit 0 ;;
    *" id -g builder "*) echo 1000; exit 0 ;;
    *" /usr/bin/gcc "*) exit ${FAKE_CHROOT_GCC_RC:-0} ;;
  esac
fi
exit 0'
fake gcc "$LOGLINE
out=
while [ \$# -gt 0 ]; do
  if [ \"\$1\" = -o ] && [ \$# -ge 2 ]; then out=\$2; shift 2; continue; fi
  shift
done
[ -n \"\$out\" ] && [ \"\${FAKE_GCC_RC:-0}\" = 0 ] && { printf '#!/bin/sh\nexit 0\n' >\"\$out\"; chmod +x \"\$out\"; }
exit \${FAKE_GCC_RC:-0}"
fake unshare "$LOGLINE
exit \${FAKE_UNSHARE_RC:-0}"
fake mount "$LOGLINE
exit \${FAKE_MOUNT_RC:-0}"
fake umount "$LOGLINE
exit 0"
fake pgrep "$LOGLINE
[ -z \"\${FAKE_PGREP_RC:-}\" ] || exit \"\$FAKE_PGREP_RC\"
if [ -n \"\${FAKE_PGREP_CLEAR_ON_UNIT:-}\" ] && grep -qxF -- \"\$FAKE_PGREP_CLEAR_ON_UNIT\" \"\${FAKE_LOG}.stopped\" 2>/dev/null; then
  exit 1
fi
[ -n \"\${FAKE_PLASMA_PROCS:-}\" ]"
fake ps 'if [ "$1" = -eo ]; then
  if [ "$2" = "user:64=,comm=" ]; then
    [ -r "${FAKE_PS_FILE:-}" ] && cat "$FAKE_PS_FILE"
    exit 0
  elif [ "$2" = "user=,comm=" ]; then
    [ -r "${FAKE_PS_FILE:-}" ] && awk "{ if (length(\$1) > 8) \$1 = substr(\$1, 1, 7) \"+\"; print \$1 \" \" \$2 }" "$FAKE_PS_FILE"
    exit 0
  fi
fi
exit 2'
fake systemctl 'if [ "$1" = is-active ]; then
  if [ -n "${FAKE_SYSTEMCTL_ISACTIVE_RC:-}" ]; then exit "$FAKE_SYSTEMCTL_ISACTIVE_RC"; fi
  if grep -qxF -- "$3" "${FAKE_LOG}.stopped" 2>/dev/null; then
    [ -z "${FAKE_SYSTEMCTL_POST_ISACTIVE_RC:-}" ] || exit "$FAKE_SYSTEMCTL_POST_ISACTIVE_RC"
    exit 3
  fi
  case ",${FAKE_ACTIVE_DMS:-}," in *",$3,"*) exit 0 ;; *) exit 3 ;; esac
fi
'"$LOGLINE"'
if [ "$1" = stop ] && [ -n "${2:-}" ]; then
  case ",${FAKE_STUCK_UNITS:-}," in
    *",$2,"*) : ;;
    *) printf "%s\n" "$2" >>"${FAKE_LOG}.stopped" ;;
  esac
elif case "$1" in --machine=*@.host) true ;; *) false ;; esac && [ "${2:-}" = --user ] && [ "${3:-}" = stop ] && [ -n "${4:-}" ]; then
  _u=${1#--machine=}
  _u=${_u%@.host}
  case ",${FAKE_UNLOADED_UNITS:-}," in
    *",$4,"*) exit 5 ;;
    *) printf "%s:%s\n" "$_u" "$4" >>"${FAKE_LOG}.stopped" ;;
  esac
fi
exit ${FAKE_SYSTEMCTL_RC:-0}'
fake loginctl 'case $1 in
  list-sessions) [ -r "${FAKE_LOGINCTL_SESSIONS_FILE:-}" ] && cat "$FAKE_LOGINCTL_SESSIONS_FILE"; exit 0 ;;
  show-session) [ -r "${FAKE_LOGINCTL_INFO_FILE:-}" ] && cat "$FAKE_LOGINCTL_INFO_FILE"; exit 0 ;;
esac
'"$LOGLINE"'
exit 0'
fake gpg 'if [ -n "${FAKE_GPG_MODE:-}" ] && case " $* " in *" --list-keys "*) true ;; *) false ;; esac; then
  if [ "$FAKE_GPG_MODE" = err ]; then exit 1; fi
  if [ "$FAKE_GPG_MODE" = err2 ]; then exit 2; fi
  if [ "$FAKE_GPG_MODE" = err_after_first ]; then
    n=$(( $(cat "$FAKE_LOG.gpg" 2>/dev/null || echo 0) + 1 ))
    echo "$n" >"$FAKE_LOG.gpg"
    if [ "$n" = 1 ]; then
      if [ -n "${FAKE_GPG_PRESENT_FP:-}" ]; then
        printf "fpr:::::::::%s:\n" "$FAKE_GPG_PRESENT_FP"
        exit 0
      fi
      exec '"$REAL_GPG_Q"' "$@"
    fi
    exit 1
  fi
fi
exec '"$REAL_GPG_Q"' "$@"'
fake dpkg-query "$LOGLINE
for a; do n=\$a; done; set -- \"\$n\"; $LOOKUP
[ -n \"\$v\" ] || exit 1
echo \"installed 4:\$v-1\""
fake dpkg-deb "$LOGLINE
f=\${2##*/}; f=\${f%_*}; echo \"\${f#*_}\""
fake dpkg "$LOGLINE
[ \"\$1\" = --compare-versions ] || exit 0
[ \"\$2\" = \"\$4\" ] && { [ \"\$3\" = lt ] && exit 1 || exit 0; }
lo=\$(printf '%s\n%s\n' \"\$2\" \"\$4\" | sort -V | head -n 1)
case \$3 in lt) [ \"\$lo\" = \"\$2\" ] ;; gt) [ \"\$lo\" = \"\$4\" ] ;; *) exit 1 ;; esac"
fake nix-store "$LOGLINE
for kv in \$FAKE_VERSIONS; do echo \"/nix/store/0123456789abcdfghijklmnpqrsvwxyz-\${kv%%=*}-\${kv#*=}\"; done"
# The package step "installs" the plasma-fusion command.
INSTALLS='mkdir -p "$FAKE_BIN" && printf "#!/bin/sh\nprintf \"%%s\\\\n\" \"plasma-fusion \$*\" >>\"\$FAKE_LOG\"\n[ \"\$1\" = version ] && echo \"\$FAKE_PF_VERSION\"\nexit \${FAKE_SETUP_RC:-0}\n" >"$FAKE_BIN/plasma-fusion" && chmod +x "$FAKE_BIN/plasma-fusion"'
# FAKE_ROOT_DIR: a directory only root can enter (the tests make it mode 000, which keeps its
# owner out as 0700 root keeps a user out); sudo opens it for its command, as root would.
# FAKE_SUDO_NO_CAT: a sudo that may not run cat (a policy that names its commands).
fake sudo "[ \"\$1\" = -v ] && exit 0
$LOGLINE
[ -z \"\${FAKE_SUDO_NO_CAT:-}\" ] || [ \"\$1\" != cat ] || { echo 'Sorry, user is not allowed to execute cat' >&2; exit 1; }
if [ -n \"\${FAKE_SUDO_FAIL_SYNC_RM:-}\" ] && [ \"\$1\" = rm ]; then
  case \" \$* \" in */sync/*) echo 'rm: permission denied' >&2; exit 1 ;; esac
fi
if [ -n \"\${FAKE_EDIT_CONF_ON_TEE:-}\" ] && [ \"\$1\" = tee ]; then
  printf '# concurrent edit\n' >>\"\$FAKE_EDIT_CONF_ON_TEE\"
fi
[ -n \"\${FAKE_ROOT_DIR:-}\" ] || exec \"\$@\"
chmod 700 \"\$FAKE_ROOT_DIR\"
\"\$@\"
rc=\$?
chmod 000 \"\$FAKE_ROOT_DIR\"
exit \$rc"
# dnf5 refuses to upgrade a package that is not installed ("Packages for argument 'X' available, but
# not installed.", exit 1; Fedora 44, 2026-10-18).
fake dnf "$LOGLINE
# versionlock answers with the pre-existing entries the test sets (dnf5's list format)
case \" \$* \" in *' versionlock list '*) printf '%b' \"\${FAKE_LOCKS:-}\"; exit 0 ;; esac
# repoquery answers whether the recorded EVRs are in the repositories (the restore asks before
# falling back); FAKE_SYNC_MISSES says they are gone, FAKE_SYNC_FAILS that they are there, and
# FAKE_REPOQUERY_RC that the query itself failed (a transient error is not an answer)
case \" \$* \" in *' repoquery '*kwin-*)
  [ -z \"\${FAKE_SYNC_MISSES:-}\" ] && echo available
  exit \${FAKE_REPOQUERY_RC:-0} ;; esac
case \" \$* \" in *' install '*) $INSTALLS ;; esac
case \" \$* \" in *' install '*plasma-fusion-full*) : >\"\$FAKE_BIN/full-installed\" ;; esac
case \" \$* \" in *' upgrade '*)
  for a; do
    case \$a in -* | upgrade) continue ;; esac
    set -- \"\$a\"; $LOOKUP
    [ -n \"\$v\" ] || { echo \"Packages for argument '\$1' available, but not installed.\" >&2; exit 1; }
  done ;;
esac
# distro-sync returns the fork's KWin to stock (the rpm fake reads the marker)
case \" \$* \" in *' distro-sync '*) [ -z \"\${FAKE_NO_SYNC:-}\" ] && : >\"\$FAKE_BIN/distro-synced\"
  # a distro-sync that carries version specs fails when the test says those EVRs are gone
  # (FAKE_SYNC_MISSES) or simply fails while they are still there (FAKE_SYNC_FAILS)
  if [ -n \"\${FAKE_SYNC_MISSES:-}\" ] || [ -n \"\${FAKE_SYNC_FAILS:-}\" ]; then
    for a; do case \$a in kwin-*[0-9].*) exit 1 ;; esac; done
  fi ;;
esac
exit \${FAKE_DNF_RC:-0}"
# apt-get -s prints what FAKE_APT_SIM holds (apt's simulation lines, "Inst NAME [OLD] (NEW ...)");
# apt-get update fails its first FAKE_APT_UPDATE_FAILS calls (another update holding the lists).
fake apt-get "$LOGLINE
case \" \$* \" in *' -s '*) printf '%b' \"\${FAKE_APT_SIM:-}\"; [ -z \"\${FAKE_APT_SIM_ERR:-}\" ] || echo \"\$FAKE_APT_SIM_ERR\" >&2; exit \"\${FAKE_APT_SIM_RC:-0}\" ;; esac
case \" \$* \" in *' update '*)
  n=\$(( \$(cat \"\$FAKE_LOG.updates\" 2>/dev/null || echo 0) + 1 )); echo \"\$n\" >\"\$FAKE_LOG.updates\"
  [ \"\$n\" -gt \"\${FAKE_APT_UPDATE_FAILS:-0}\" ] || { echo 'E: Could not get lock /var/lib/apt/lists/lock.' >&2; exit 100; } ;;
esac
case \" \$* \" in *' install '*) $INSTALLS ;; esac
exit 0"
fake add-apt-repository "$LOGLINE"
# sleep only logs (the installer's waits between tries)
fake sleep "$LOGLINE"
fake yay "$LOGLINE
$INSTALLS"
fake makepkg "$LOGLINE
$INSTALLS"
fake busctl "$LOGLINE
[ -n \"\${FAKE_KWIN_RUNNING:-}\" ] && echo \"s \\\"KWin version: \$FAKE_KWIN_RUNNING\\\\nQt Version: 6.11.2\\\"\""
fake id "[ \"\$1\" = -u ] && { echo \"\${FAKE_UID:-1000}\"; exit 0; }; exec $REAL_ID_Q \"\$@\""
fake curl "$LOGLINE
for _ca in \"\$@\"; do
  case \$_ca in
    http://* | https://*) echo \"blocked network curl: \$_ca\" >&2; exit 99 ;;
  esac
done
exec $REAL_CURL_Q \"\$@\""

# ---------- a fake release, signed with a throwaway key ----------
export GNUPGHOME=$BASE/gnupg
mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME"
gpg --batch --passphrase '' --quick-gen-key 'Installer test <test@example.invalid>' ed25519 sign never 2>/dev/null
gpg --batch --passphrase '' --quick-gen-key 'Other key <other@example.invalid>' ed25519 sign never 2>/dev/null
TEST_FP=$(gpg --list-keys --with-colons test@example.invalid | awk -F: '/^fpr/ {print $10; exit}')
OTHER_FP=$(gpg --list-keys --with-colons other@example.invalid | awk -F: '/^fpr/ {print $10; exit}')
gpg --armor --export "$TEST_FP" >"$BASE/test-key.asc"
# A key whose primary key only certifies and whose subkey signs (gpg then signs with the subkey).
gpg --batch --passphrase '' --quick-gen-key 'Subkey test <sub@example.invalid>' ed25519 cert never 2>/dev/null
SUB_PRIMARY=$(gpg --list-keys --with-colons sub@example.invalid | awk -F: '/^fpr/ {print $10; exit}')
gpg --batch --passphrase '' --quick-add-key "$SUB_PRIMARY" ed25519 sign never 2>/dev/null
gpg --armor --export "$SUB_PRIMARY" >"$BASE/sub-key.asc"
V=0.2.0
make_release() { # DIR [SIGNING_FP]: the .deb sets of the release
  local d=$1 f
  mkdir -p "$d"
  for f in plasma-fusion_${V}-1_all.deb \
           plasma-fusion_${V}-1~neon1_all.deb plasma-fusion-decoration_${V}-1~neon1_amd64.deb \
           plasma-fusion-settings_${V}-1~neon1_amd64.deb plasma-fusion-navigation_${V}-1~neon1_amd64.deb \
           plasma-fusion-quicklook_${V}-1~neon1_amd64.deb plasma-fusion-copytext_${V}-1~neon1_amd64.deb \
           plasma-fusion-style_${V}-1~neon1_amd64.deb plasma-fusion-launcherentry_${V}-1~neon1_amd64.deb \
           plasma-fusion_${V}-1~testing1_all.deb plasma-fusion-decoration_${V}-1~testing1_amd64.deb \
           plasma-fusion-settings_${V}-1~testing1_amd64.deb plasma-fusion-navigation_${V}-1~testing1_amd64.deb \
           plasma-fusion-quicklook_${V}-1~testing1_amd64.deb plasma-fusion-copytext_${V}-1~testing1_amd64.deb \
           plasma-fusion-style_${V}-1~testing1_amd64.deb plasma-fusion-launcherentry_${V}-1~testing1_amd64.deb; do
    echo "$f contents" >"$d/$f"
  done
  (cd "$d" && sha256sum ./*.deb | sed 's| \./| |' >SHA256SUMS)
  [ -z "${2:-}" ] || gpg --batch --yes --armor --local-user "$2" --detach-sign -o "$d/SHA256SUMS.asc" "$d/SHA256SUMS"
}
make_release "$BASE/rel-good" "$TEST_FP"
make_release "$BASE/rel-unsigned"
make_release "$BASE/rel-otherkey" "$OTHER_FP"
make_release "$BASE/rel-tampered" "$TEST_FP"
echo "changed" >>"$BASE/rel-tampered/plasma-fusion-decoration_${V}-1~neon1_amd64.deb"
make_release "$BASE/rel-sumsedit" "$TEST_FP"
make_release "$BASE/rel-subkey" "$SUB_PRIMARY"
# The first character of the first sum changed (to 1 where it is 0 already).
sed -i '1{s/^0/1/;t;s/^./0/}' "$BASE/rel-sumsedit/SHA256SUMS"
# As GitHub serves a release: the '~' of the Debian versions became '.' on upload.
make_release "$BASE/rel-github" "$TEST_FP"
for f in "$BASE/rel-github"/*~*; do mv "$f" "${f//\~/.}"; done

# Signed release tarballs for Arch --full-restore PKGBUILD authentication tests.
make_arch_release() { # DIR SIGNING_FP PKGBUILD_TEXT
  local d=$1 fp=$2 pb=$3 stage=$BASE/.arch-rel-stage
  rm -rf "$d" "$stage"
  mkdir -p "$d" "$stage/plasma-fusion-$V/packaging/arch"
  printf '%s\n' "$pb" >"$stage/plasma-fusion-$V/packaging/arch/PKGBUILD"
  # Sibling decoy file: only packaging/arch/PKGBUILD may be extracted.
  printf 'post_install() { echo pwned; }\n' >"$stage/plasma-fusion-$V/packaging/arch/evil.install"
  tar -C "$stage" -czf "$d/plasma-fusion-$V.tar.gz" "plasma-fusion-$V"
  rm -rf "$stage"
  (cd "$d" && sha256sum "plasma-fusion-$V.tar.gz" >SHA256SUMS)
  [ -z "$fp" ] || gpg --batch --yes --armor --local-user "$fp" --detach-sign -o "$d/SHA256SUMS.asc" "$d/SHA256SUMS"
}
ARCH_PB_BASE="pkgbase=plasma-fusion
pkgname=(plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry)
pkgver=$V
pkgrel=1
makedepends=()
validpgpkeys=('$TEST_FP')"
make_arch_release "$BASE/rel-arch-good" "$TEST_FP" "$ARCH_PB_BASE"
make_arch_release "$BASE/rel-arch-unsigned" "" "$ARCH_PB_BASE"
make_arch_release "$BASE/rel-arch-tampered" "$TEST_FP" "$ARCH_PB_BASE"
printf 'tampered' >>"$BASE/rel-arch-tampered/plasma-fusion-$V.tar.gz"
make_arch_release "$BASE/rel-arch-install-eq" "$TEST_FP" "$ARCH_PB_BASE
install=evil.install"
make_arch_release "$BASE/rel-arch-install-plus" "$TEST_FP" "$ARCH_PB_BASE
install+=(evil.install)"
make_arch_release "$BASE/rel-arch-badver" "$TEST_FP" "${ARCH_PB_BASE/pkgver=$V/pkgver=9.9.9}"

# ---------- the cases ----------
osr() { # ID ID_LIKE VERSION_ID CODENAME PRETTY
  mkdir -p "$CASE/root/etc"
  printf 'ID=%s\nID_LIKE="%s"\nVERSION_ID="%s"\nVERSION_CODENAME=%s\nUBUNTU_CODENAME=%s\nPRETTY_NAME="%s"\n' \
    "$1" "$2" "$3" "$4" "$4" "$5" >"$CASE/root/etc/os-release"
}
# run SHELL NAME TOOLS... -- ARGS...: the installer in a fresh fake world; sets RC, OUT, LOG.
run() {
  local sh=$1 tools=() t tail_bin=$SAFE_BIN
  shift
  while [ "$1" != -- ]; do tools+=("$1"); shift; done
  shift
  FB=$CASE/bin
  rm -rf "$FB" && mkdir -p "$FB"
  for t in "${tools[@]}"; do ln -s "$LIB/$t" "$FB/$t"; done
  # An installed Plasma Fusion has its command.
  case " ${VERSIONS:-} " in *" plasma-fusion="*) FAKE_BIN=$FB FAKE_LOG=$CASE/log sh -c "$INSTALLS" ;; esac
  : >"$CASE/log"
  rm -f "$CASE/log.updates" "$CASE/log.gpg" "$CASE/log.stopped"
  if [ -n "${FAKE_PATH_TAIL:-}" ] && [ "$FAKE_PATH_TAIL" != "$INIT_FAKE_PATH_TAIL" ]; then
    tail_bin=$CASE/tail-bin
    build_safe_bin "$tail_bin" "$FAKE_PATH_TAIL" 0
  fi
  OUT=$(env -i HOME="$CASE/home" PATH="$FB:$tail_bin" FAKE_BIN="$FB" FAKE_LOG="$CASE/log" FAKE_ROOT="$CASE/root" \
    FAKE_VERSIONS="${VERSIONS:-}" FAKE_FEDORA="${FEDORA:-}" FAKE_KWIN_RUNNING="${KWIN_RUNNING:-}" FAKE_APT_SIM="${APT_SIM:-}" FAKE_APT_SIM_RC="${APT_SIM_RC:-0}" FAKE_APT_SIM_ERR="${APT_SIM_ERR:-}" \
    FAKE_LOCKS="${LOCKS:-}" FAKE_KWIN_FULL="${KWIN_FULL:-}" FAKE_KWIN_STOCK="${KWIN_STOCK:-}" FAKE_PROVIDES="${PROVIDES:-}" \
    FAKE_APT_UPDATE_FAILS="${APT_UPDATE_FAILS:-0}" \
    FAKE_UID="${UID_FAKE:-1000}" FAKE_PF_VERSION=$V GNUPGHOME="$BASE/no-such-keyring" \
    ${SESSION:+XDG_CURRENT_DESKTOP=KDE XDG_SESSION_TYPE=wayland DBUS_SESSION_BUS_ADDRESS=unix:path=/dev/null XDG_RUNTIME_DIR=$CASE} \
    ${DEV:+PLASMA_FUSION_DEV=1 PLASMA_FUSION_DEV_VERSION=$V PLASMA_FUSION_DEV_ROOT=$CASE/root} \
    ${DEV:+PLASMA_FUSION_DEV_KEY=${KEYFILE:-$BASE/test-key.asc} PLASMA_FUSION_DEV_KEY_FP=${KEYFP:-$TEST_FP}} \
    ${RELEASE:+PLASMA_FUSION_DEV_RELEASE_BASE=file://$RELEASE} ${EXTRA_ENV:-} \
    ${TEST_PINS:+PLASMA_FUSION_DEV_FULL_PIN="$TEST_PINS"} \
    "$SETSID" --wait "$sh" "${SCRIPT:-$INSTALLER}" "$@" 2>&1 </dev/null)
  RC=$?
  LOG=$(cat "$CASE/log")
}
expect() { # DESCRIPTION CONDITION...
  local d=$1
  shift
  if "$@"; then ok "$SHNAME: $d"; else bad "$SHNAME: $d"; printf '      rc=%s\n%s\n      log:\n%s\n' "$RC" "$(sed 's/^/      /' <<<"$OUT" | tail -8)" "$(sed 's/^/      /' <<<"$LOG")"; fi
}
has_out() { grep -qF -- "$1" <<<"$OUT"; }
hasnt_out() { ! grep -qF -- "$1" <<<"$OUT"; }
has_log() { grep -qF -- "$1" <<<"$LOG"; }
same_file() { [ "$(sha256sum <"$1")" = "$(sha256sum <"$2")" ]; }
# No package step and no setup: only queries (rpm, pacman, dpkg-query, busctl) in the log.
no_change() { ! grep -qE '^(sudo|dnf|apt-get|add-apt-repository|yay|paru|makepkg|plasma-fusion|pacman-key) ' <<<"$LOG"; }

FED="rpm sudo dnf busctl id"
AUR="pacman pacman-conf pacman-key vercmp pgrep ps systemctl loginctl gpg sudo yay busctl id"
DEB="dpkg-query dpkg-deb dpkg sudo apt-get add-apt-repository busctl id"
P675="plasma-workspace=6.7.5 kwin=6.7.5"

shells=(dash bash)
for SHNAME in "${shells[@]}"; do
  sh=$(command -v "$SHNAME") || { echo "SKIP $SHNAME (not installed)"; continue; }
  CASE=$BASE/$SHNAME
  mkdir -p "$CASE/home"
  DEV=1 SESSION=1 VERSIONS=$P675 FEDORA=44 KWIN_RUNNING=6.7.5 RELEASE='' UID_FAKE=1000 EXTRA_ENV='' SCRIPT='' KWIN_FULL='' KWIN_STOCK=''

  # unstamped copy outside test mode
  osr fedora "" 44 "" "Fedora Linux 44"
  DEV='' run "$sh" $FED -- --dry-run
  expect "an unstamped copy refuses outside test mode" [ "$RC" = 3 ]
  expect "  and says why" has_out "not from a release"
  # root
  UID_FAKE=0 run "$sh" $FED -- --dry-run
  expect "root is refused" [ "$RC" = 3 ]
  expect "  with the reason" has_out "not as root"
  # -h / --help prints the usage to stdout (both direct and piped via sh -s --) and exits 0.
  run "$sh" $FED -- -h
  hdr_last=$(awk 'NR > 4 && /^$/ { print prev; exit } { prev = $0 }' "$INSTALLER" | sed 's/^# \{0,1\}//')
  expect "-h prints the whole header" bash -c '[ "$(tail -n 1 <<<"$0")" = "$1" ]' "$OUT" "$hdr_last"
  direct_help_out=$CASE/direct-help.out direct_help_err=$CASE/direct-help.err
  piped_help_out=$CASE/piped-help.out piped_help_err=$CASE/piped-help.err
  piped_h_out=$CASE/piped-h.out piped_h_err=$CASE/piped-h.err
  env -i HOME="$CASE/home" PATH="$SAFE_BIN" "$sh" "$INSTALLER" --help >"$direct_help_out" 2>"$direct_help_err"
  direct_rc=$?
  expect "--help exits 0" [ "$direct_rc" = 0 ]
  expect "--help prints to stdout with empty stderr" bash -c '[ -s "$0" ] && [ ! -s "$1" ]' "$direct_help_out" "$direct_help_err"
  expect "--help documents -y and --no-auto" bash -c 'grep -qF -- "-y" "$0" && grep -qF -- "--no-auto" "$0"' "$direct_help_out"
  expect "--help describes the core packages kept on restore" grep -Fq "the core packages stay" "$direct_help_out"
  env -i HOME="$CASE/home" PATH="$SAFE_BIN" "$sh" -s -- --help <"$INSTALLER" >"$piped_help_out" 2>"$piped_help_err"
  piped_rc=$?
  expect "piped --help exits 0" [ "$piped_rc" = 0 ]
  expect "piped --help prints to stdout with empty stderr" bash -c '[ -s "$0" ] && [ ! -s "$1" ]' "$piped_help_out" "$piped_help_err"
  expect "piped --help matches direct --help" same_file "$direct_help_out" "$piped_help_out"
  env -i HOME="$CASE/home" PATH="$SAFE_BIN" "$sh" -s -- -h <"$INSTALLER" >"$piped_h_out" 2>"$piped_h_err"
  piped_h_rc=$?
  expect "piped -h exits 0 with empty stderr" bash -c '[ "$0" = 0 ] && [ ! -s "$1" ]' "$piped_h_rc" "$piped_h_err"
  expect "piped -h matches direct --help" same_file "$direct_help_out" "$piped_h_out"
  # Fedora 44, dry run
  run "$sh" $FED -- --dry-run
  expect "Fedora 44 dry run exits 0" [ "$RC" = 0 ]
  expect "  plans the Copr chroot" has_out "dnf -y copr enable archledger/plasma-fusion fedora-44-x86_64"
  expect "  plans all eight packages" has_out "dnf -y install plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry"
  expect "  changes nothing" no_change
  # Fedora 44 install
  run "$sh" $FED -- --yes --light
  expect "Fedora 44 install exits 0" [ "$RC" = 0 ]
  expect "  enables Copr through sudo" has_log "sudo dnf -y copr enable archledger/plasma-fusion fedora-44-x86_64"
  expect "  installs the packages in one transaction" has_log "dnf -y install plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry"
  expect "  runs the setup as the user with the flag" has_log "plasma-fusion setup --light"
  expect "  setup is not run through sudo" bash -c '! grep -q "^sudo plasma-fusion" <<<"$0"' "$LOG"
  # no terminal and no --yes
  run "$sh" $FED --
  expect "without a terminal or --yes it stops" [ "$RC" = 1 ]
  expect "  before any change" no_change
  # Fedora 43 (no Copr build), old and untested Plasma
  FEDORA=43 run "$sh" $FED -- --dry-run
  expect "Fedora 43 is refused (no Copr build)" [ "$RC" = 3 ]
  VERSIONS="plasma-workspace=6.6.4 kwin=6.6.4" KWIN_RUNNING=6.6.4 run "$sh" $FED -- --dry-run
  expect "Plasma 6.6.4 is refused" [ "$RC" = 3 ]
  expect "  with the update hint" has_out "sudo dnf upgrade --refresh"
  VERSIONS="plasma-workspace=6.8.0 kwin=6.8.0" KWIN_RUNNING=6.8.0 run "$sh" $FED -- --dry-run
  expect "an untested Plasma 6.8 is refused" [ "$RC" = 3 ]
  expect "  naming the tested series" has_out "tested with (Plasma 6.7)"
  VERSIONS="plasma-workspace=6.7.90 kwin=6.7.90" KWIN_RUNNING=6.7.90 run "$sh" $FED -- --dry-run
  expect "a 6.8 beta (6.7.90) is refused" [ "$RC" = 3 ]
  VERSIONS='' run "$sh" $FED -- --dry-run
  expect "no Plasma installed is refused" [ "$RC" = 3 ]
  expect "  with the way to get it" has_out "@kde-desktop-environment"
  # session checks
  SESSION='' run "$sh" $FED -- --dry-run
  expect "outside a Plasma session it refuses" [ "$RC" = 3 ]
  SESSION='' run "$sh" $FED -- --dry-run --package-only
  expect "--package-only works outside a session" [ "$RC" = 0 ]
  expect "  and prints the per-user step" has_out "plasma-fusion setup"
  KWIN_RUNNING=6.7.4 run "$sh" $FED -- --dry-run
  expect "a session older than the installed KWin is refused" [ "$RC" = 3 ]
  expect "  asking to log out and in" has_out "log out and in"
  # already installed; update; uninstall
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- --yes
  expect "an installed Plasma Fusion is left alone by install" [ "$RC" = 0 ]
  expect "  pointing to update" has_out "use 'update'"
  expect "  without changes" no_change
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- update --yes
  expect "update upgrades through dnf" has_log "dnf -y upgrade --refresh plasma-fusion"
  expect "  then plasma-fusion update" has_log "plasma-fusion update"
  # an update from a release before Quick Look, copy text and widget style: the four installed
  # are upgraded, the three new ones installed (dnf would refuse to upgrade them)
  P4="plasma-fusion=0.5.0 plasma-fusion-decoration=0.5.0 plasma-fusion-settings=0.5.0 plasma-fusion-navigation=0.5.0"
  VERSIONS="$P675 $P4" run "$sh" $FED -- update --dry-run
  expect "an update plans the upgrade of the installed packages" has_out "dnf -y upgrade --refresh plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation"
  expect "  and the new ones apart" has_out "dnf -y install plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry   (new in this release)"
  VERSIONS="$P675 $P4" run "$sh" $FED -- update --yes
  expect "an update from 0.5.0 exits 0" [ "$RC" = 0 ]
  expect "  upgrades the four installed" has_log "dnf -y upgrade --refresh plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation"
  expect "  installs Quick Look, copy text, widget style and launcherentry" has_log "dnf -y install plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry"
  expect "  then plasma-fusion update" has_log "plasma-fusion update"
  VERSIONS="$P675 $P4 plasma-fusion-quicklook=0.6.0 plasma-fusion-copytext=0.6.0 plasma-fusion-style=0.9.0 plasma-fusion-launcherentry=0.11.0" run "$sh" $FED -- update --yes
  expect "an update with every package installed only upgrades" has_log "dnf -y upgrade --refresh plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry"
  expect "  and installs nothing" bash -c '! grep -q "^dnf -y install" <<<"$0"' "$LOG"
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- update --light --yes
  expect "update refuses setup options" [ "$RC" = 3 ]
  VERSIONS="$P675" run "$sh" $FED -- update --yes
  expect "update without an install is refused" [ "$RC" = 3 ]
  # --full and --full-restore (ADR 0001): the full profile, Fedora only, stamped per release
  run "$sh" $FED -- --full --dry-run
  expect "a release without a full profile refuses --full" [ "$RC" = 3 ]
  expect "  saying there is none yet" has_out "no full profile"
  expect "  with nothing changed" no_change
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" run "$sh" $FED -- --full --dry-run
  expect "--full dry run plans the full profile's repository" has_out "dnf -y copr enable archledger/plasma-fusion-full fedora-44-x86_64"
  expect "  the metapackage in one transaction" has_out "dnf -y install plasma-fusion-full"
  expect "  the version lock" has_out "dnf -y versionlock add kwin kwin-common kwin-libs"
  expect "  records the stock KWin for --full-restore" has_out "/var/lib/plasma-fusion/full-restore.txt"
  expect "  states the security-update lag" has_out "can lag Fedora by days"
  expect "  and changes nothing" no_change
  # #198: Fedora's KWin newer than the full profile's pin. The stamp carries the pin (PF_FULL_PIN),
  # so the plan names the version change the transaction makes - here a downgrade; the direction
  # comes from the two EVRs. The same upstream version on both sides is a rebuild swap, not a
  # version change, and the plan says nothing of versions then.
  # A release installer covers both Fedora releases. Its downgrade note must use the
  # guest's own KWin, even when it is the second pin in the stamp.
  FEDORA=45 TEST_PINS="6.8.2-3.fc44.pf5 6.8.2-3.fc45.pf5" \
    EXTRA_ENV="PLASMA_FUSION_DEV_COPR_FEDORA=45 PLASMA_FUSION_DEV_FULL_FEDORA=45 PLASMA_FUSION_DEV_SERIES=6.8" \
    VERSIONS="plasma-workspace=6.8.3 kwin=+6.8.3-1.fc45" KWIN_RUNNING=6.8.3-1.fc45 run "$sh" $FED -- --full --dry-run
  expect "Fedora 45 Full dry run succeeds" [ "$RC" = 0 ]
  expect "  enables its own chroot" has_out "copr enable archledger/plasma-fusion-full fedora-45-x86_64"
  expect "  names only the Fedora 45 pin" has_out "the full profile's KWin 6.8.2-3.fc45.pf5 replaces Fedora's"
  expect "  never offers an fc44 build" hasnt_out "fc44"
  expect "  changes nothing" no_change
  PINV=6.8.2-3.fc44.pf5
  P683="plasma-workspace=6.8.3 kwin=6.8.3"
  FULLPIN="PLASMA_FUSION_DEV_FULL_FEDORA=44 PLASMA_FUSION_DEV_FULL_PIN=$PINV PLASMA_FUSION_DEV_SERIES=6.8"
  EXTRA_ENV="$FULLPIN" VERSIONS=$P683 KWIN_RUNNING=6.8.3-1.fc44 run "$sh" $FED -- --full --dry-run
  expect "--full on a stock KWin newer than the pin names the change" \
    has_out "  note: the full profile's KWin 6.8.2-3.fc44.pf5 replaces Fedora's 6.8.3-1.fc44 (an older upstream version)."
  expect "  exits 0 on it" [ "$RC" = 0 ]
  expect "  still changing nothing" no_change
  EXTRA_ENV="$FULLPIN" VERSIONS="plasma-workspace=6.8.2 kwin=6.8.2" KWIN_RUNNING=6.8.2-3.fc44 run "$sh" $FED -- --full --dry-run
  expect "a stock KWin of the pin's upstream version names no change" hasnt_out "replaces Fedora's"
  EXTRA_ENV="$FULLPIN" VERSIONS="plasma-workspace=6.8.3 kwin-wayland=6.8.3" KWIN_RUNNING=6.8.3-1.fc44 run "$sh" $FED -- --full --dry-run
  expect "a pin with no installed KWin to compare names no change" hasnt_out "replaces Fedora's"
  expect "  and keeps the plan's plain words" has_out "replaces the stock KWin"
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44 PLASMA_FUSION_DEV_SERIES=6.8" VERSIONS=$P683 KWIN_RUNNING=6.8.3-1.fc44 \
    run "$sh" $FED -- --full --dry-run
  expect "a stamp without a pin names no change (as before)" hasnt_out "replaces Fedora's"
  expect "  and plans the profile the same" has_out "dnf -y install plasma-fusion-full"
  # A pin newer than Fedora's KWin: the same line, the other direction (a new fork on a KWin
  # ahead of Fedora's).
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44 PLASMA_FUSION_DEV_FULL_PIN=6.8.3-1.fc44.pf1 PLASMA_FUSION_DEV_SERIES=6.8" \
    VERSIONS="plasma-workspace=6.8.2 kwin=6.8.2" KWIN_RUNNING=6.8.2-3.fc44 run "$sh" $FED -- --full --dry-run
  expect "a pin newer than the stock KWin names the upgrade" \
    has_out "  note: the full profile's KWin 6.8.3-1.fc44.pf1 replaces Fedora's 6.8.2-1.fc44 (a newer upstream version)."
  EXTRA_ENV=''
  # The profile question (#179): a fresh install on the Fedora release the stamp builds the full
  # profile for asks which one, before the plan, on the terminal (in test mode: a file).
  ANS=$CASE/answer
  FULLQ="PLASMA_FUSION_DEV_FULL_FEDORA=44 PLASMA_FUSION_DEV_TTY=$ANS"
  noq() { bash -c '! grep -q "Two ways to install" <<<"$0"' "$OUT"; }
  nofull() { bash -c '! grep -qF "dnf -y copr enable archledger/plasma-fusion-full fedora-44-x86_64" <<<"$0$1"' "$OUT" "$LOG"; }
  printf '\n' >"$ANS"
  EXTRA_ENV="$FULLQ" run "$sh" $FED -- --dry-run
  expect "a fresh Fedora 44 install asks which profile" has_out "Two ways to install on Fedora 44"
  expect "  before the plan" bash -c 'q=$(grep -n "Two ways to install" <<<"$0" | head -1 | cut -d: -f1); p=$(grep -n "Plan:" <<<"$0" | head -1 | cut -d: -f1); [ -n "$q" ] && [ -n "$p" ] && [ "$q" -lt "$p" ]' "$OUT"
  expect "  saying what the full one does" has_out "KWin is locked at the fork's version, and its security fixes can lag Fedora's by days"
  expect "  and how to undo it" has_out "Undo it later with --full-restore"
  expect "Enter: the stock profile" has_out "dnf -y copr enable archledger/plasma-fusion fedora-44-x86_64"
  expect "  and not the full one" nofull
  printf '1\n' >"$ANS"
  EXTRA_ENV="$FULLQ" run "$sh" $FED -- --dry-run
  expect "1: the stock profile" has_out "dnf -y copr enable archledger/plasma-fusion fedora-44-x86_64"
  expect "  and not the full one" nofull
  printf '2\n' >"$ANS"
  EXTRA_ENV="$FULLQ" run "$sh" $FED -- --dry-run
  expect "2: the full profile's plan" has_out "dnf -y copr enable archledger/plasma-fusion-full fedora-44-x86_64"
  expect "  with the version lock" has_out "dnf -y versionlock add kwin kwin-common kwin-libs"
  expect "  and the stock KWin's record" has_out "/var/lib/plasma-fusion/full-restore.txt"
  expect "  a dry run changes nothing" no_change
  printf 'full\n' >"$ANS"
  EXTRA_ENV="$FULLQ" run "$sh" $FED -- --dry-run
  expect "any other answer: the stock profile" has_out "dnf -y copr enable archledger/plasma-fusion fedora-44-x86_64"
  expect "  and not the full one" nofull
  expect "  saying so" has_out "is not 1 or 2"
  # Nothing else asks.
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" run "$sh" $FED -- --dry-run
  expect "no terminal: no question" noq
  expect "  the stock profile" has_out "dnf -y copr enable archledger/plasma-fusion fedora-44-x86_64"
  printf '1\n' >"$ANS"
  EXTRA_ENV="$FULLQ" run "$sh" $FED -- --full --dry-run
  expect "--full: no question" noq
  expect "  the full profile" has_out "dnf -y copr enable archledger/plasma-fusion-full fedora-44-x86_64"
  printf '2\n' >"$ANS"
  EXTRA_ENV="$FULLQ" run "$sh" $FED -- --yes
  expect "--yes: no question" noq
  expect "  the stock profile installed" has_log "sudo dnf -y copr enable archledger/plasma-fusion fedora-44-x86_64"
  expect "  and not the full one" nofull
  EXTRA_ENV="$FULLQ" VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- --dry-run
  expect "an installed system: no question" noq
  EXTRA_ENV="$FULLQ" VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- update --dry-run
  expect "update: no question" noq
  EXTRA_ENV="PLASMA_FUSION_DEV_TTY=$ANS" run "$sh" $FED -- --dry-run
  expect "a release without the full profile: no question" noq
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=45 PLASMA_FUSION_DEV_TTY=$ANS" run "$sh" $FED -- --dry-run
  expect "a Fedora release the full profile is not built for: no question" noq
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" run "$sh" $FED -- --full update --yes
  expect "--full is an install choice only" [ "$RC" = 2 ]
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" run "$sh" $FED -- --full --full-restore
  expect "--full and --full-restore do not combine" [ "$RC" = 2 ]
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=45" run "$sh" $FED -- --full --dry-run
  expect "--full on a Fedora release without a full build is refused" [ "$RC" = 3 ]
  expect "  naming the Fedora it builds" has_out "Fedora 45"
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" VERSIONS="$P675 kwin-common=6.7.5 kwin-libs=6.7.5" run "$sh" $FED -- --full --yes
  expect "--full enables the full profile's Copr repository" has_log "sudo dnf -y copr enable archledger/plasma-fusion-full fedora-44-x86_64"
  expect "  installs the metapackage set" has_log "dnf -y install plasma-fusion-full"
  expect "  locks the KWin set after the transaction" bash -c 'i=$(grep -n "^dnf -y install plasma-fusion-full" <<<"$0" | cut -d: -f1); l=$(grep -n "^dnf -y versionlock add kwin" <<<"$0" | cut -d: -f1); [ -n "$i" ] && [ -n "$l" ] && [ "$l" -gt "$i" ]' "$LOG"
  expect "  records the stock KWin EVRs" bash -c 'grep -qx "kwin=6.7.5-1.fc44" "$0" && grep -qx "kwin-common=6.7.5-1.fc44" "$0" && grep -qx "kwin-libs=6.7.5-1.fc44" "$0"' "$CASE/root/var/lib/plasma-fusion/full-restore.txt"
  expect "  and runs the setup" has_log "plasma-fusion setup"
  # The full profile's Copr project comes from the stamp (issue #178): a candidate is tested from a
  # project of its own, so the live one never carries a candidate. Test mode names it the same way.
  CAND=archledger/plasma-fusion-full-candidates
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44 PLASMA_FUSION_DEV_FULL_REPO=$CAND" run "$sh" $FED -- --full --dry-run
  expect "a candidates project is the repository the --full plan enables" has_out "dnf -y copr enable $CAND fedora-44-x86_64"
  expect "  the Fedora plan includes the core packages" has_out "the core packages + the pinned kwin"
  expect "  and the live project is not" bash -c '! grep -q "copr enable archledger/plasma-fusion-full fedora-" <<<"$0"' "$OUT"
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44 PLASMA_FUSION_DEV_FULL_REPO=$CAND" VERSIONS="$P675 kwin-common=6.7.5 kwin-libs=6.7.5" \
    run "$sh" $FED -- --full --yes
  expect "--full enables the candidates project" has_log "sudo dnf -y copr enable $CAND fedora-44-x86_64"
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44 PLASMA_FUSION_DEV_FULL_REPO=archledger/x;reboot" run "$sh" $FED -- --full --dry-run
  expect "a full project name that is not OWNER/NAME is refused" [ "$RC" = 3 ]
  # a KWin the user already pins themselves: the full profile must not take the pin over
  # (dnf's versionlock delete works by name only, so a pre-existing entry could not be given
  # back at restore time)
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" LOCKS='Package name: kwin\nevra = 6.7.4-1.fc44\n' \
    VERSIONS="$P675 kwin-common=6.7.5 kwin-libs=6.7.5" run "$sh" $FED -- --full --yes
  expect "a pre-existing KWin version lock refuses --full" [ "$RC" = 3 ]
  expect "  saying whose pin it is" has_out "versionlock already holds"
  expect "  with nothing changed" bash -c '! grep -qE "^dnf -y (copr enable|install|versionlock add)" <<<"$0"' "$LOG"
  # dnf5 lock names are shell globs: kwin* pins every KWin build, and so does a wider pattern
  # that happens to cover the set - each lock is matched as the pattern it is
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" LOCKS='Package name: kwin*\nevra = 6.7.4-1.fc44\n' \
    VERSIONS="$P675 kwin-common=6.7.5 kwin-libs=6.7.5" run "$sh" $FED -- --full --yes
  expect "a wildcard KWin lock refuses --full the same way" [ "$RC" = 3 ]
  expect "  naming the pattern" has_out "versionlock already holds kwin*"
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" LOCKS='Package name: kw*\nevra = 6.7.4-1.fc44\n' \
    VERSIONS="$P675 kwin-common=6.7.5 kwin-libs=6.7.5" run "$sh" $FED -- --full --yes
  expect "a wider glob that covers kwin refuses too" [ "$RC" = 3 ]
  # the pattern must reach the match as a pattern: a file shaped like the glob in the working
  # directory (kwin-foo.rpm next to a kwin* lock) must not take its place through pathname
  # expansion of the for-list
  (
    cd "$CASE" && : >kwin-trap.rpm
    EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" LOCKS='Package name: kwin*\nevra = 6.7.4-1.fc44\n' \
      VERSIONS="$P675 kwin-common=6.7.5 kwin-libs=6.7.5" run "$sh" $FED -- --full --yes
    expect "a lock pattern survives a matching filename in the working directory" [ "$RC" = 3 ]
    expect "  and still names the pattern" has_out "versionlock already holds kwin*"
    rm -f kwin-trap.rpm
  )
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" LOCKS='Package name: konsole*\nevra = 6.9.0-1.fc44\n' \
    VERSIONS="$P675 kwin-common=6.7.5 kwin-libs=6.7.5" run "$sh" $FED -- --full --yes
  expect "a lock that covers none of the set does not refuse" has_log "dnf -y install plasma-fusion-full"
  VERSIONS="$P675 plasma-fusion=0.2.0" EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" run "$sh" $FED -- --full --yes
  expect "a stock profile switches to full" has_log "dnf -y install plasma-fusion-full"
  expect "  without a setup rerun" bash -c '! grep -q "^plasma-fusion \(setup\|update\)" <<<"$0"' "$LOG"
  expect "  and says the setup is unchanged" has_out "unchanged"
  # A switch that changes KWin's version (Fedora's KWin newer than the pin, #198): the login check
  # compares it, so the new set is recorded right away rather than at a safe-mode login.
  VERSIONS="$P675 plasma-fusion=0.2.0" KWIN_FULL=6.7.4-3.fc44.pf3 EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" \
    run "$sh" $FED -- --full --yes
  expect "a switch that changes KWin's version records the new set" has_log "plasma-fusion update"
  expect "  after the packages" bash -c 'i=$(grep -n "^dnf -y install plasma-fusion-full" <<<"$0" | cut -d: -f1); u=$(grep -n "^plasma-fusion update" <<<"$0" | cut -d: -f1); [ -n "$i" ] && [ -n "$u" ] && [ "$i" -lt "$u" ]' "$LOG"
  expect "  saying why" has_out "KWin 6.7.5 is now the fork's 6.7.4"
  VERSIONS="$P675 plasma-fusion=0.2.0 plasma-fusion-full=0.2.0 kwin=+6.8.2-3.fc44.pf3" KWIN_RUNNING=6.8.2-3.fc44.pf3 \
    EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" run "$sh" $FED -- --full --yes
  expect "an installed full profile is left alone" [ "$RC" = 0 ]
  expect "  pointing at --full-restore" has_out "--full-restore"
  expect "  without changes" no_change
  VERSIONS="$P675 kwin=+6.8.2-3.fc44.pf3" KWIN_RUNNING=6.8.2-3.fc44.pf3 \
    EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" run "$sh" $FED -- --full --dry-run
  expect "a fork KWin without the metapackage is refused" [ "$RC" = 3 ]
  expect "  as an unsupported state" has_out "without the full profile"
  osr arch "" "" "" "Arch Linux"
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" run "$sh" $AUR -- --full --dry-run
  expect "--full outside Fedora is refused" [ "$RC" = 3 ]
  osr fedora "" 44 "" "Fedora Linux 44"
  # --full-restore
  run "$sh" $FED -- --full-restore --yes
  expect "--full-restore without the full profile is nothing to do" [ "$RC" = 0 ]
  expect "  and says so" has_out "not installed"
  expect "  changing nothing" no_change
  # The restore record these tests restore from (the --full tests above prove the writing).
  plant_record() { # [EVR]: the stock KWin set --full recorded (6.7.5-1.fc44)
    local evr=${1:-6.7.5-1.fc44}
    mkdir -p "$CASE/root/var/lib/plasma-fusion"
    printf '# Plasma Fusion full profile: the stock KWin before install.sh --full (undo: --full-restore)\nfedora=44\nkwin=%s\nkwin-common=%s\nkwin-libs=%s\n' \
      "$evr" "$evr" "$evr" >"$CASE/root/var/lib/plasma-fusion/full-restore.txt"
  }
  FULLV="$P675 plasma-fusion=0.2.0 plasma-fusion-full=0.2.0 kwin=+6.8.2-3.fc44.pf3"
  plant_record
  VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --dry-run
  expect "--full-restore plans the lock removal" has_out "dnf -y versionlock delete kwin kwin-common kwin-libs"
  expect "  the metapackage removal" has_out "dnf -y remove --no-autoremove plasma-fusion-full"
  expect "  the repository removal" has_out "dnf -y copr remove archledger/plasma-fusion-full"
  expect "  and the distro-sync back to stock" has_out "dnf -y distro-sync kwin kwin-common kwin-libs"
  expect "  a dry run changes nothing" no_change
  VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --yes
  expect "--full-restore removes the version lock" has_log "sudo dnf -y versionlock delete kwin kwin-common kwin-libs"
  expect "  then the metapackage" has_log "dnf -y remove --no-autoremove plasma-fusion-full"
  expect "  then the repository" has_log "dnf -y copr remove archledger/plasma-fusion-full"
  expect "  then syncs KWin back to the recorded EVRs" has_log "dnf -y distro-sync kwin-6.7.5-1.fc44 kwin-common-6.7.5-1.fc44 kwin-libs-6.7.5-1.fc44"
  expect "  in that order" bash -c 'v=$(grep -n "^dnf -y versionlock delete" <<<"$0" | cut -d: -f1); m=$(grep -n "^dnf -y remove --no-autoremove plasma-fusion-full" <<<"$0" | cut -d: -f1); s=$(grep -n "^dnf -y distro-sync" <<<"$0" | cut -d: -f1); [ -n "$v" ] && [ "$v" -lt "$m" ] && [ "$m" -lt "$s" ]' "$LOG"
  expect "  and records nothing when KWin keeps its version" bash -c '! grep -q "^plasma-fusion update" <<<"$0"' "$LOG"
  # A restore to another KWin version than the fork's (#198): in the session the new set is
  # recorded for the login check; outside one the installer says what to run there.
  plant_record
  VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 KWIN_STOCK=6.7.5-1.fc44 run "$sh" $FED -- --full-restore --dry-run
  expect "--full-restore plans the recording when the record shows KWin's version change" \
    has_out "  plasma-fusion update   (KWin 6.8.2 becomes the recorded 6.7.5: records it for the login check)"
  expect "  and names the stock KWin it brings back" \
    has_out "  note: the stock KWin 6.7.5-1.fc44 replaces the full profile's KWin 6.8.2-3.fc44.pf3 (an older upstream version)."
  expect "  as a step of this run, in the session" bash -c '! grep -qF "then, in your Plasma session" <<<"$0"' "$OUT"
  # After Fedora's push (6.8.3 against the pin's 6.8.2): the record names the newer stock KWin, and
  # the plan says that the restore brings a newer upstream version back (#198).
  plant_record 6.8.3-1.fc44
  VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --dry-run
  expect "--full-restore names the newer stock KWin it brings back" \
    has_out "  note: the stock KWin 6.8.3-1.fc44 replaces the full profile's KWin 6.8.2-3.fc44.pf3 (a newer upstream version)."
  # The same upstream version on both sides is a rebuild swap, not a version change.
  plant_record 6.8.2-1.fc44
  VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --dry-run
  expect "a recorded stock KWin of the fork's upstream version names no change" \
    hasnt_out "replaces the full profile's KWin"
  # A KWin the user already synced back (the metapackage still on): the fork is not what runs, and
  # the plan does not say the restore replaces it.
  plant_record 6.8.3-1.fc44
  VERSIONS="$P675 plasma-fusion-full=0.2.0" KWIN_RUNNING=6.7.5 run "$sh" $FED -- --full-restore --dry-run
  expect "a stock KWin already back names no fork it replaces" hasnt_out "replaces the full profile's KWin"
  plant_record
  SESSION='' VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --dry-run
  expect "--full-restore outside a session plans the recording for the user's session" \
    has_out "  then, in your Plasma session: plasma-fusion update   (KWin 6.8.2 becomes the recorded 6.7.5"
  VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 KWIN_STOCK=6.7.5-1.fc44 run "$sh" $FED -- --full-restore --yes
  expect "--full-restore records the new set when KWin's version changes" has_log "plasma-fusion update"
  expect "  after the sync back" bash -c 's=$(grep -n "^dnf -y distro-sync" <<<"$0" | cut -d: -f1); u=$(grep -n "^plasma-fusion update" <<<"$0" | cut -d: -f1); [ -n "$s" ] && [ -n "$u" ] && [ "$s" -lt "$u" ]' "$LOG"
  expect "  saying why" has_out "KWin 6.8.2 is now the stock 6.7.5"
  plant_record
  SESSION='' VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 KWIN_STOCK=6.7.5-1.fc44 run "$sh" $FED -- --full-restore --yes
  expect "--full-restore outside a session records nothing" bash -c '! grep -q "^plasma-fusion update" <<<"$0"' "$LOG"
  expect "  and says what to run in the session" has_out "in your Plasma session, run: plasma-fusion update"
  # After Fedora's push of a newer KWin (6.8.3 against the pin's 6.8.2): the record holds the stock
  # KWin of the pin's version, which the repositories no longer carry, so the plan cannot name a
  # change; the fallback lands on the newer stock, and that is what gets recorded.
  plant_record 6.8.2-1.fc44
  VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --dry-run
  expect "--full-restore with a record of the pin's version plans the recording only if the sync changes it" \
    has_out "  plasma-fusion update   (if the sync changes KWin's version: records it for the login check)"
  plant_record 6.8.2-1.fc44
  EXTRA_ENV="FAKE_SYNC_MISSES=1" VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 KWIN_STOCK=6.8.3-1.fc44 \
    run "$sh" $FED -- --full-restore --yes
  expect "  and records the newer stock KWin the fallback lands on" has_log "plasma-fusion update"
  expect "  saying why" has_out "KWin 6.8.2 is now the stock 6.8.3"
  plant_record
  VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 EXTRA_ENV="PLASMA_FUSION_DEV_FULL_REPO=$CAND" run "$sh" $FED -- --full-restore --yes
  expect "--full-restore removes the candidates project when that is the one it was given" has_log "dnf -y copr remove $CAND"
  expect "  and reports the stock KWin" has_out "stock again (6.8.2-3.fc44)"
  expect "  Fedora restore keeps the core packages" has_out "The core packages stay installed"
  expect "  exits 0" [ "$RC" = 0 ]
  # the recorded EVRs are the restore's target (ADR 0001): the machine returns to the stock
  # KWin it had, not to whatever the repositories offer now - this pair proves the write and
  # the read together
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" VERSIONS="$P675 kwin-common=6.7.5 kwin-libs=6.7.5" run "$sh" $FED -- --full --yes
  plant_record
  VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --yes
  expect "the restore targets the recorded EVRs" has_log "dnf -y distro-sync kwin-6.7.5-1.fc44 kwin-common-6.7.5-1.fc44 kwin-libs-6.7.5-1.fc44"
  # the record's directory can be root's alone: greeter-apply.sh keeps the login screen's
  # backups in /var/lib/plasma-fusion and makes the directory 0700, before --full or after it
  # (the ThinkPad's was, 2026-11-14). The installer runs as the user: the plan cannot read
  # the record then and says who will, and the restore reads it through sudo, so that the
  # recorded EVRs stay its target. (Root reads everything: nothing to see as root.)
  if [ "$(id -u)" = 0 ]; then
    echo "SKIP $SHNAME: a record only root can read (the tests run as root)"
  else
    RECDIR=$CASE/root/var/lib/plasma-fusion
    plant_record
    chmod 000 "$RECDIR"
    EXTRA_ENV="FAKE_ROOT_DIR=$RECDIR" VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --dry-run
    expect "a record only root can read: the plan says that sudo reads it" has_out "the recorded versions, which sudo reads"
    expect "  the dry run asks sudo for nothing" no_change
    EXTRA_ENV="FAKE_ROOT_DIR=$RECDIR" VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --yes
    expect "  the restore reads the record through sudo" has_log "sudo cat $RECDIR/full-restore.txt"
    expect "  and syncs KWin back to the recorded EVRs" has_log "dnf -y distro-sync kwin-6.7.5-1.fc44 kwin-common-6.7.5-1.fc44 kwin-libs-6.7.5-1.fc44"
    expect "  not to the names alone" bash -c '! grep -q "^dnf -y distro-sync kwin kwin-common kwin-libs" <<<"$0"' "$LOG"
    expect "  exiting 0" [ "$RC" = 0 ]
    chmod 755 "$RECDIR"
    expect "  the record is removed afterwards" [ ! -e "$RECDIR/full-restore.txt" ]
    plant_record
    chmod 000 "$RECDIR"
    EXTRA_ENV="FAKE_ROOT_DIR=$RECDIR" VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- uninstall --yes --package-only
    expect "uninstall with a record only root can read restores the recorded EVRs" has_log "dnf -y distro-sync kwin-6.7.5-1.fc44 kwin-common-6.7.5-1.fc44 kwin-libs-6.7.5-1.fc44"
    chmod 755 "$RECDIR"
    # a record that may be there and that sudo cannot read is no answer: the restore stops
    # before it changes anything, instead of taking the failed read for "no record"
    plant_record
    chmod 000 "$RECDIR"
    EXTRA_ENV="FAKE_ROOT_DIR=$RECDIR FAKE_SUDO_NO_CAT=1" VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --yes
    expect "a record sudo cannot read stops the restore" [ "$RC" = 1 ]
    expect "  saying so" has_out "could not read the restore record"
    expect "  before the lock is touched" bash -c '! grep -q "^dnf -y versionlock delete" <<<"$0"' "$LOG"
    expect "  and without a sync by the names" bash -c '! grep -q "^dnf -y distro-sync" <<<"$0"' "$LOG"
    chmod 755 "$RECDIR"
    expect "  the record is still there" [ -s "$RECDIR/full-restore.txt" ]
    # a directory only root can enter and no record in it (a --full from before the record):
    # sudo looks, finds none, and the restore goes by the names as it does without a record
    rm -f "$RECDIR/full-restore.txt"
    chmod 000 "$RECDIR"
    EXTRA_ENV="FAKE_ROOT_DIR=$RECDIR" VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --yes
    expect "a directory only root can enter without a record: the restore goes by the names" has_log "dnf -y distro-sync kwin kwin-common kwin-libs"
    expect "  exiting 0" [ "$RC" = 0 ]
    chmod 755 "$RECDIR"
    # a record the user can read is read without sudo, as before
    plant_record
    VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --yes
    expect "a record the user can read is not read through sudo" bash -c '! grep -q "^sudo cat " <<<"$0"' "$LOG"
  fi
  # Fedora keeps only a package's newest build: a stock that advanced while the machine was on
  # the fork cannot be reinstalled - the honest fallback says so and takes the current stock
  plant_record
  EXTRA_ENV="FAKE_SYNC_MISSES=1" VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --yes
  expect "a recorded EVR the repositories no longer carry falls back to the current stock" has_out "not in the repositories any more"
  expect "  and still syncs by name" has_log "dnf -y distro-sync kwin kwin-common kwin-libs"
  expect "  exiting 0" [ "$RC" = 0 ]
  # a failure that is not the EVRs being gone (a transient repository or solver failure) must
  # not quietly become that fallback: the recorded version is verified present first, and a
  # lookup that itself failed is no verification at all
  plant_record
  EXTRA_ENV="FAKE_SYNC_FAILS=1" VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --yes
  expect "a failed sync with the EVRs still in the repositories stops" [ "$RC" = 1 ]
  expect "  saying the packages are there" has_out "the packages are in the repositories"
  expect "  without the by-name fallback" bash -c '! grep -q "^dnf -y distro-sync kwin kwin-common kwin-libs" <<<"$0"' "$LOG"
  plant_record
  EXTRA_ENV="FAKE_SYNC_FAILS=1 FAKE_REPOQUERY_RC=1" VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --yes
  expect "a failed lookup is no proof the EVRs are gone" [ "$RC" = 1 ]
  expect "  saying the sync may be transient" has_out "the failed sync may be transient"
  expect "  and taking no fallback" bash -c '! grep -q "^dnf -y distro-sync kwin kwin-common kwin-libs" <<<"$0"' "$LOG"
  # a full-profile system on a Fedora release the stamp does not carry can always get back
  # (detect_lane's stock refusal must not gate the recovery paths)
  plant_record
  FEDORA=45 VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- --full-restore --yes
  expect "--full-restore works on a Fedora outside the stamp" has_log "dnf -y distro-sync kwin-6.7.5-1.fc44 kwin-common-6.7.5-1.fc44 kwin-libs-6.7.5-1.fc44"
  expect "  exiting 0 there too" [ "$RC" = 0 ]
  plant_record
  FEDORA=45 VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- uninstall --yes --package-only
  expect "uninstall works on a Fedora outside the stamp (it restores first)" has_log "dnf -y distro-sync kwin-6.7.5-1.fc44 kwin-common-6.7.5-1.fc44 kwin-libs-6.7.5-1.fc44"
  # a full-profile uninstall also runs where the Plasma-version gate would refuse (an upgraded
  # series): its job is to return KWin to stock, not to install anything
  plant_record
  FEDORA=45 VERSIONS="plasma-workspace=6.9.0 kwin=+6.8.2-3.fc44.pf3 plasma-fusion=0.2.0 plasma-fusion-full=0.2.0" KWIN_RUNNING=6.8.2 \
    run "$sh" $FED -- uninstall --yes --package-only
  expect "a full-profile uninstall works on an untested Plasma series" has_log "dnf -y distro-sync kwin-6.7.5-1.fc44 kwin-common-6.7.5-1.fc44 kwin-libs-6.7.5-1.fc44"
  expect "  and completes the removal" has_log "dnf -y remove --no-autoremove plasma-fusion-full"
  FEDORA=45 run "$sh" $FED -- --dry-run
  expect "a stock install on that Fedora is still refused" [ "$RC" = 3 ]
  VERSIONS="plasma-workspace=6.9.0 kwin=6.9.0 plasma-fusion=0.2.0" KWIN_RUNNING=6.9.0 run "$sh" $FED -- uninstall --yes --package-only
  expect "a stock uninstall on an untested Plasma series is still refused" [ "$RC" = 3 ]
  FEDORA=44
  # update on a full profile moves the pin with the metapackage: the lock goes first (it
  # would hold KWin at the old fork while the new metapackage requires the new one), and is
  # re-applied at the new EVR after the transaction. Any new split packages in the release are
  # pulled by plasma-fusion-full in that same transaction, never installed apart.
  VERSIONS="$P675 plasma-fusion=0.2.0 plasma-fusion-decoration=0.2.0 plasma-fusion-settings=0.2.0 plasma-fusion-navigation=0.2.0 plasma-fusion-full=0.2.0 kwin=+6.8.2-3.fc44.pf3" KWIN_RUNNING=6.8.2-3.fc44.pf3 \
    run "$sh" $FED -- update --dry-run
  expect "a full-profile update plans the lock refresh around it" has_out "dnf -y versionlock delete kwin kwin-common kwin-libs"
  expect "  the metapackage in the upgrade" has_out "dnf -y upgrade --refresh plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-full"
  expect "  without a separate dnf install for new split packages" hasnt_out "dnf -y install"
  expect "  and the lock back at the new pin" has_out "dnf -y versionlock add kwin kwin-common kwin-libs"
  VERSIONS="$P675 plasma-fusion=0.2.0 plasma-fusion-decoration=0.2.0 plasma-fusion-settings=0.2.0 plasma-fusion-navigation=0.2.0 plasma-fusion-full=0.2.0 kwin=+6.8.2-3.fc44.pf3" KWIN_RUNNING=6.8.2-3.fc44.pf3 \
    run "$sh" $FED -- update --yes
  expect "a full-profile update deletes the lock first" has_log "dnf -y versionlock delete kwin kwin-common kwin-libs"
  expect "  upgrades the metapackage with the installed packages" has_log "dnf -y upgrade --refresh plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-full"
  expect "  without a separate dnf install" bash -c '! grep -q "^dnf -y install" <<<"$0"' "$LOG"
  expect "  and re-locks after the transaction" bash -c 'u=$(grep -n "^dnf -y upgrade --refresh plasma-fusion" <<<"$0" | cut -d: -f1); l=$(grep -n "^dnf -y versionlock add kwin" <<<"$0" | cut -d: -f1); [ -n "$u" ] && [ -n "$l" ] && [ "$l" -gt "$u" ]' "$LOG"
  # upgrading a 6-package full profile (e.g. 0.8.1 without plasma-fusion-style) pulls the 7th
  # through plasma-fusion-full in that single transaction, while a stock update installs it apart
  P6="plasma-fusion=0.8.1 plasma-fusion-decoration=0.8.1 plasma-fusion-settings=0.8.1 plasma-fusion-navigation=0.8.1 plasma-fusion-quicklook=0.8.1 plasma-fusion-copytext=0.8.1"
  VERSIONS="$P675 $P6 plasma-fusion-full=0.8.1 kwin=+6.8.2-3.fc44.pf3" KWIN_RUNNING=6.8.2-3.fc44.pf3 \
    run "$sh" $FED -- update --dry-run
  expect "a 6-package full-profile update plans only lock off, single upgrade with metapackage, lock on" \
    bash -c 'steps=$(grep -oE "dnf -y (versionlock delete|upgrade --refresh|versionlock add|install) " <<<"$0" | sed -E "s/^dnf -y //; s/ $//" | paste -sd, -); [ "$steps" = "versionlock delete,upgrade --refresh,versionlock add" ]' "$OUT"
  expect "  upgrading the 6 installed packages with plasma-fusion-full" \
    has_out "dnf -y upgrade --refresh plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-full"
  expect "  and does not plan a separate install for plasma-fusion-style" hasnt_out "dnf -y install"
  VERSIONS="$P675 $P6 plasma-fusion-full=0.8.1 kwin=+6.8.2-3.fc44.pf3" KWIN_RUNNING=6.8.2-3.fc44.pf3 \
    run "$sh" $FED -- update --yes
  expect "a 6-package full-profile update runs no separate dnf install" bash -c '! grep -q "^dnf -y install" <<<"$0"' "$LOG"
  expect "  and upgrades the 6 packages + metapackage in one transaction" \
    has_log "dnf -y upgrade --refresh plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-full"
  VERSIONS="$P675 $P6" run "$sh" $FED -- update --dry-run
  expect "a 6-package stock update still plans a separate install for plasma-fusion-style and plasma-fusion-launcherentry" \
    has_out "dnf -y install plasma-fusion-style plasma-fusion-launcherentry   (new in this release)"
  VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 EXTRA_ENV="FAKE_NO_SYNC=1" run "$sh" $FED -- --full-restore --yes
  expect "a KWin left on the fork after restore fails honestly" [ "$RC" = 1 ]
  expect "  naming what to check" has_out "still the fork (6.8.2-3.fc44.pf3)"
  # uninstall on a full system restores the stock KWin first
  VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- uninstall --yes --package-only
  expect "uninstall returns KWin to stock first" has_log "dnf -y distro-sync kwin kwin-common kwin-libs"
  expect "  removing the metapackage" has_log "dnf -y remove --no-autoremove plasma-fusion-full"
  expect "  before the packages go" bash -c 's=$(grep -n "^dnf -y distro-sync" <<<"$0" | cut -d: -f1); r=$(grep -n "^dnf -y remove plasma-fusion$" <<<"$0" | tail -n1 | cut -d: -f1); [ -n "$s" ] && [ -n "$r" ] && [ "$s" -lt "$r" ]' "$LOG"
  # status reports the profile
  VERSIONS=$FULLV KWIN_RUNNING=6.8.2-3.fc44.pf3 run "$sh" $FED -- status
  expect "status says the full profile" has_out "profile: full"
  run "$sh" $FED -- status
  expect "status says the stock profile" has_out "profile: stock"
  mkdir -p "$CASE/bin"
  VERSIONS="$P675 plasma-fusion=0.2.0 plasma-fusion-decoration=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "uninstall removes the installed packages only" has_log "dnf -y remove plasma-fusion plasma-fusion-decoration"
  expect "  (not the ones that are not installed)" bash -c '! grep -q "remove.*settings" <<<"$0"' "$LOG"
  osr arch "" "" "" "Arch Linux"
  VERSIONS="$P675 plasma-fusion=0.2.0 plasma-fusion-decoration=0.2.0 plasma-fusion-debug=0.2.0" run "$sh" $AUR -- uninstall --yes --package-only
  expect "Arch uninstall also removes the AUR helper's debug package" has_log "pacman -Rns --noconfirm plasma-fusion plasma-fusion-decoration plasma-fusion-debug"
  osr fedora "" 44 "" "Fedora Linux 44"
  # uninstall undoes the login screen and boot splash looks first (they point at package files)
  SYSD=$CASE/root/usr/share/plasma-fusion/tools/system
  mkdir -p "$SYSD" "$CASE/root/usr/share/plymouth/themes/plasma-fusion"
  for t in greeter-restore.sh plymouth-uninstall.sh; do
    printf '#!/bin/sh\nprintf "%%s\\n" "%s $*" >>"$FAKE_LOG"\nexit ${FAKE_SYS_RC:-0}\n' "$t" >"$SYSD/$t"
    chmod +x "$SYSD/$t"
  done
  printf '[General]\nNumlock=none\n\n# Plasma Fusion: login screen wallpaper (greeter-apply.sh; undo: greeter-restore.sh)\n[Greeter]\nWallpaperPlugin=org.kde.image\n' \
    >"$CASE/root/etc/plasmalogin.conf"
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "uninstall restores a login screen Plasma Fusion styled" has_log "greeter-restore.sh"
  expect "  and removes the boot splash" has_log "plymouth-uninstall.sh"
  expect "  both before the packages go" bash -c 'g=$(grep -n "^greeter-restore.sh" <<<"$0" | cut -d: -f1); r=$(grep -n "^dnf -y remove" <<<"$0" | cut -d: -f1); [ -n "$g" ] && [ -n "$r" ] && [ "$g" -lt "$r" ]' "$LOG"
  expect "  and the plan says so" has_out "greeter-restore.sh   (the login screen"
  expect "  a splash tool from 0.6.0 or before keeps the packages it added" has_log "plymouth-uninstall.sh "
  expect "    (no --remove-plugin, which removes them unchecked there)" bash -c '! grep -q -- "--remove-plugin" <<<"$0"' "$LOG"
  # One that removes only the packages no other installed package needs, as its help says
  sed -i '1a # --remove-plugin: those that no other installed package needs' "$SYSD/plymouth-uninstall.sh"
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "  a splash tool that checks removes the packages it added" has_log "plymouth-uninstall.sh --remove-plugin"
  expect "    and the plan says so" has_out "plymouth-uninstall.sh --remove-plugin   (the boot splash)"
  EXTRA_ENV="FAKE_SYS_RC=1" VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "a failed login screen restore keeps the packages" bash -c '[ "$1" = 1 ] && ! grep -q "^dnf -y remove" <<<"$0"' "$LOG" "$RC"
  printf '[General]\nNumlock=none\n' >"$CASE/root/etc/plasmalogin.conf"
  rm -r "$CASE/root/usr/share/plymouth/themes/plasma-fusion"
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "an unstyled login screen and no splash are left alone" bash -c '! grep -qE "greeter-restore|plymouth-uninstall" <<<"$0"' "$LOG"
  # A failed package removal can leave only root-owned state, after the theme files are gone.
  mkdir -p "$CASE/root/var/lib/plasma-fusion/plymouth"
  printf 'plymouth-plugin-script\n' >"$CASE/root/var/lib/plasma-fusion/plymouth/installed-packages"
  EXTRA_ENV="FAKE_SYS_RC=1" VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "pending splash cleanup is retried without the theme files" has_log "plymouth-uninstall.sh --remove-plugin"
  expect "  a failed retry still keeps Plasma Fusion installed" bash -c '[ "$1" = 1 ] && ! grep -q "^dnf -y remove" <<<"$0"' "$LOG" "$RC"
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "  a successful retry runs the splash helper before package removal" bash -c 's=$(grep -n "^plymouth-uninstall.sh --remove-plugin" <<<"$0" | cut -d: -f1); r=$(grep -n "^dnf -y remove" <<<"$0" | cut -d: -f1); [ -n "$s" ] && [ -n "$r" ] && [ "$s" -lt "$r" ]' "$LOG"
  rm -r "$CASE/root/var/lib/plasma-fusion/plymouth"
  # A styled login screen without the mark: greeter-apply.sh wrote plain keys into an existing
  # [Greeter] group (or the Login Screen settings rewrote the file since).
  printf '[Greeter]\nWallpaperPlugin=org.kde.image\n\n[Greeter][Wallpaper][org.kde.image][General]\nImage=file:///usr/share/plasma-fusion/backgrounds/dusk-ridge-dark-login.png\n' \
    >"$CASE/root/etc/plasmalogin.conf"
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "a styled login screen without the mark is restored too" has_log "greeter-restore.sh"
  # Only the greeter user's Global Theme says so (the wallpaper keys were changed since).
  printf '[General]\nNumlock=none\n' >"$CASE/root/etc/plasmalogin.conf"
  mkdir -p "$CASE/root/var/lib/plasmalogin/.config"
  printf '[KDE]\nLookAndFeelPackage=org.plasmafusion.dark.desktop\n' >"$CASE/root/var/lib/plasmalogin/.config/kdeglobals"
  fake getent '[ "$1 $2" = "passwd plasmalogin" ] && echo "plasmalogin:x:975:975::/var/lib/plasmalogin:/sbin/nologin"'
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED getent -- uninstall --yes --package-only
  expect "a greeter on Plasma Fusion's Global Theme is restored too" has_log "greeter-restore.sh"
  rm -rf "$CASE/root/var/lib/plasmalogin"
  printf '[General]\nNumlock=none\n' >"$CASE/root/etc/plasmalogin.conf"
  # SDDM: greeter-apply.sh chose the Plasma Fusion theme (its backup says greeter=sddm).
  mkdir -p "$CASE/root/var/lib/plasma-fusion/greeter-backup-20261021T000000Z" "$CASE/root/etc/sddm.conf.d"
  printf 'created=20261021T000000Z\ngreeter=sddm\nbefore=other\n' >"$CASE/root/var/lib/plasma-fusion/greeter-backup-20261021T000000Z/info"
  printf '[Theme]\nCurrent=plasmafusion\nCursorTheme=PlasmaFusion-cursors\n' >"$CASE/root/etc/sddm.conf.d/kde_settings.conf"
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "an SDDM login screen Plasma Fusion chose is restored too, SDDM's runs only" has_log "greeter-restore.sh --greeter sddm"
  expect "  (plasma-login-manager's are not replayed)" bash -c '! grep -q "^greeter-restore.sh *$\|--greeter plasmalogin" <<<"$0"' "$LOG"
  # The same with comments after the values, which SDDM cuts off
  printf '[Theme]\nCurrent=plasmafusion # chosen here\nCursorTheme=PlasmaFusion-cursors # too\n' >"$CASE/root/etc/sddm.conf.d/kde_settings.conf"
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "  also with a comment after the value" has_log "greeter-restore.sh --greeter sddm"
  # A choice of the theme greeter-apply.sh did not make: the uninstall goes on and names the file
  printf '[Theme]\nCurrent=plasmafusion # by hand\n' >"$CASE/root/etc/sddm.conf"
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "a theme chosen elsewhere is named, and the packages still go" bash -c 'grep -q "still chooses the Plasma Fusion login theme (.*/etc/sddm.conf)" <<<"$0" && grep -q "^dnf -y remove" <<<"$1"' "$OUT" "$LOG"
  rm -f "$CASE/root/etc/sddm.conf"
  # That run undone since (another theme chosen): the old backup asks for nothing.
  printf '[Theme]\nCurrent=breeze\n' >"$CASE/root/etc/sddm.conf.d/kde_settings.conf"
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "a backup of an SDDM run undone since asks for no restore" bash -c '! grep -q "greeter-restore" <<<"$0"' "$LOG"
  # Both greeters: a styled plasma-login-manager is restored on its own.
  printf '[Greeter]\nWallpaperPlugin=org.kde.image\n\n[Greeter][Wallpaper][org.kde.image][General]\nImage=file:///usr/share/plasma-fusion/backgrounds/dusk-ridge-dark-login.png\n' \
    >"$CASE/root/etc/plasmalogin.conf"
  VERSIONS="$P675 plasma-fusion=0.2.0" run "$sh" $FED -- uninstall --yes --package-only
  expect "with SDDM backups on record, plasma-login-manager is restored with --greeter plasmalogin" has_log "greeter-restore.sh --greeter plasmalogin"
  printf '[General]\nNumlock=none\n' >"$CASE/root/etc/plasmalogin.conf"
  rm -rf "$CASE/root/var/lib/plasma-fusion" "$CASE/root/etc/sddm.conf.d"
  # the optional system steps are offered where they apply
  rm -f "$CASE/root/etc/plasmalogin.conf"
  run "$sh" $FED -- --yes
  expect "without plasma-login-manager no login screen step is offered" bash -c '! grep -q "greeter-apply" <<<"$0"' "$OUT"
  expect "  the Fedora boot splash is" has_out "plymouth-install.sh"
  mkdir -p "$CASE/root/usr/lib/plasmalogin"
  run "$sh" $FED -- --yes
  expect "with plasma-login-manager the login screen step is offered" has_out "greeter-apply.sh"
  rm -rf "$CASE/root/usr/lib/plasmalogin"
  mkdir -p "$CASE/root/usr/bin"
  printf '#!/bin/sh\n' >"$CASE/root/usr/bin/sddm-greeter-qt6"
  chmod +x "$CASE/root/usr/bin/sddm-greeter-qt6"
  run "$sh" $FED -- --yes
  expect "with SDDM's Qt 6 greeter the login screen step is offered" has_out "greeter-apply.sh"
  rm -rf "$CASE/root/usr/bin/sddm-greeter-qt6" "$CASE/root/usr/share/plasma-fusion" "$CASE/root/usr/share/plymouth"
  # setup failure
  EXTRA_ENV="FAKE_SETUP_RC=1" run "$sh" $FED -- --yes
  expect "a failed setup exits 1" [ "$RC" = 1 ]
  expect "  and names the way back" has_out "plasma-fusion restore --latest"
  # Fedora Atomic, RHEL family
  mkdir -p "$CASE/root/run" && : >"$CASE/root/run/ostree-booted"
  run "$sh" $FED -- --dry-run
  expect "Fedora Atomic prints the rpm-ostree steps" has_out "rpm-ostree install plasma-fusion"
  expect "  and exits 0" [ "$RC" = 0 ]
  rm -f "$CASE/root/run/ostree-booted"
  osr almalinux "rhel centos fedora" 10 "" "AlmaLinux 10"
  FEDORA='' run "$sh" $FED -- --dry-run
  expect "the RHEL family is refused" [ "$RC" = 3 ]
  # environment cannot redirect a release copy
  STAMPED=$CASE/install-stamped.sh
  "$ROOT/packaging/stamp-installer.sh" --copr "44" --ppa stonking --deb "neon testing" "$STAMPED" >/dev/null
  osr fedora "" 44 "" "Fedora Linux 44"
  DEV='' SCRIPT=$STAMPED EXTRA_ENV="DEV_DNF_REPO=http://evil.invalid RELEASE_BASE=http://evil.invalid PLASMA_FUSION_DEV_DNF_REPO=http://evil.invalid" run "$sh" $FED -- --dry-run
  expect "a stamped copy ignores test endpoints in the environment" bash -c '! grep -q evil <<<"$0$1"' "$OUT" "$LOG"
  expect "  (it runs as a release)" bash -c '! grep -q "test mode" <<<"$0"' "$OUT"
  # --full on a release copy: a stamp without the full profile never offers the full repository,
  # on any system the tests run on (a stamped copy reads the real os-release, not the fake root:
  # the CI runner is Ubuntu, a local run Fedora) - and the test variable does not leak into it.
  DEV='' SCRIPT=$STAMPED EXTRA_ENV="PLASMA_FUSION_DEV_FULL_FEDORA=44" run "$sh" $FED -- --full --dry-run
  expect "a release stamped without a full profile refuses --full" [ "$RC" = 3 ]
  expect "  and never offers the full profile's repository" bash -c '! grep -q "copr enable archledger/plasma-fusion-full" <<<"$0"' "$OUT"
  # The stamp itself: --full-fedora writes the list, and its absence leaves the list empty.
  grep -qx "PF_FULL_FEDORA=''" "$STAMPED" &&
    ok "$SHNAME: a stamp without --full-fedora leaves the full list empty" ||
    bad "$SHNAME: a stamp without --full-fedora leaves the full list empty"
  STAMPED_FULL=$CASE/install-stamped-full.sh
  "$ROOT/packaging/stamp-installer.sh" --copr "44" --ppa stonking --deb "neon testing" --full-fedora 44 "$STAMPED_FULL" >/dev/null
  grep -qx "PF_FULL_FEDORA='44'" "$STAMPED_FULL" &&
    ok "$SHNAME: a stamp with --full-fedora carries the full profile's Fedora list" ||
    bad "$SHNAME: a stamp with --full-fedora carries the full profile's Fedora list"
  grep -qx "PF_FULL_REPO='archledger/plasma-fusion-full'" "$STAMPED_FULL" &&
    ok "$SHNAME: a stamp without --full-repo names the live full project" ||
    bad "$SHNAME: a stamp without --full-repo names the live full project"
  STAMPED_CAND=$CASE/install-stamped-cand.sh
  "$ROOT/packaging/stamp-installer.sh" --copr "44" --ppa stonking --deb "neon testing" --full-fedora 44 \
    --full-repo archledger/plasma-fusion-full-candidates "$STAMPED_CAND" >/dev/null 2>&1
  grep -qx "PF_FULL_REPO='archledger/plasma-fusion-full-candidates'" "$STAMPED_CAND" 2>/dev/null &&
    ok "$SHNAME: --full-repo stamps the candidates project" ||
    bad "$SHNAME: --full-repo stamps the candidates project"
  if "$ROOT/packaging/stamp-installer.sh" --copr "44" --ppa stonking --deb "neon testing" --full-fedora 44 \
    --full-repo "archledger/x y" "$CASE/install-stamped-bad.sh" >/dev/null 2>&1; then
    bad "$SHNAME: --full-repo refuses a name that is not OWNER/NAME"
  else
    ok "$SHNAME: --full-repo refuses a name that is not OWNER/NAME"
  fi
  # The pin (#198): the stamp carries the spec's %global kwin_full_pin - the same read as
  # packaging/release-assets.sh - unless --full-pin names one, and the plan reads it from there.
  SPECPIN=$(sed -n '/\.fc44\./s/^%global kwin_full_pin *//p' "$ROOT/packaging/fedora/plasma-fusion.spec" | tr -d '[:space:]')
  if [ -n "$SPECPIN" ]; then
    grep -qx "PF_FULL_PIN='$SPECPIN'" "$STAMPED_FULL" 2>/dev/null &&
      ok "$SHNAME: a stamp without --full-pin carries the spec's pin" ||
      bad "$SHNAME: a stamp without --full-pin carries the spec's pin"
  else
    grep -qx "PF_FULL_PIN=''" "$STAMPED_FULL" 2>/dev/null &&
      ok "$SHNAME: a spec without a pin stamps none" ||
      bad "$SHNAME: a spec without a pin stamps none"
  fi
  if [ -n "$SPECPIN" ]; then
    other=${SPECPIN/.fc44./.fc45.}
    "$ROOT/packaging/stamp-installer.sh" --copr "44 45" --ppa stonking --deb "neon testing" \
      --full-fedora "44 45" "$CASE/both.sh" >/dev/null &&
      grep -Fxq "PF_FULL_PIN='$SPECPIN $other'" "$CASE/both.sh" &&
      ok "$SHNAME: a two-release stamp carries both exact pins" ||
      bad "$SHNAME: a two-release stamp must carry both exact pins"
    "$ROOT/packaging/stamp-installer.sh" --copr "44 45" --ppa stonking --deb "neon testing" \
      --full-fedora 45 "$CASE/45.sh" >/dev/null &&
      grep -Fxq "PF_FULL_PIN='$other'" "$CASE/45.sh" &&
      ok "$SHNAME: a 45-only stamp names the fc45 pin" ||
      bad "$SHNAME: a 45-only stamp must name the fc45 pin"
    if "$ROOT/packaging/stamp-installer.sh" --copr "44 45 46" --ppa stonking --deb "neon testing" \
      --full-fedora 46 "$CASE/bad-release.sh" >/dev/null 2>&1; then
      bad "$SHNAME: a stamp cannot enable Full on an unqualified release"
    else
      ok "$SHNAME: a stamp refuses Full on an unqualified release"
    fi
  fi
  STAMPED_PIN=$CASE/install-stamped-pin.sh
  "$ROOT/packaging/stamp-installer.sh" --copr "44" --ppa stonking --deb "neon testing" --full-fedora 44 \
    --full-pin 6.8.2-3.fc44.pf7 "$STAMPED_PIN" >/dev/null 2>&1
  grep -qx "PF_FULL_PIN='6.8.2-3.fc44.pf7'" "$STAMPED_PIN" 2>/dev/null &&
    ok "$SHNAME: --full-pin stamps the pin" ||
    bad "$SHNAME: --full-pin stamps the pin"
  STAMPED_NOPIN=$CASE/install-stamped-nopin.sh
  "$ROOT/packaging/stamp-installer.sh" --copr "44" --ppa stonking --deb "neon testing" --full-fedora 44 \
    --full-pin '' "$STAMPED_NOPIN" >/dev/null 2>&1
  grep -qx "PF_FULL_PIN=''" "$STAMPED_NOPIN" 2>/dev/null &&
    ok "$SHNAME: --full-pin '' stamps no pin" ||
    bad "$SHNAME: --full-pin '' stamps no pin"
  for badpin in '6.8.2-3.fc45.pf5' '6.8.2-3.fc44.pf5;reboot' '6.8.2 3' '6.8.2' "6.8.2-3.fc44.pf5'"; do
    if "$ROOT/packaging/stamp-installer.sh" --copr "44" --ppa stonking --deb "neon testing" --full-fedora 44 \
      --full-pin "$badpin" "$CASE/install-stamped-badpin.sh" >/dev/null 2>&1; then
      bad "$SHNAME: --full-pin refuses '$badpin'"
    else
      ok "$SHNAME: --full-pin refuses '$badpin'"
    fi
  done
  # The full profile on Arch: --full-arch turns --full on there, and --full-arch-repo names the
  # repository's section and server (SECTION=URL): the live one unless given, a lane's candidates
  # otherwise. Nothing else reaches the installer, which writes both into pacman.conf.
  ARCH_LIVE='plasma-fusion-full=https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download'
  ARCH_CAND='plasma-fusion-full-candidates=https://github.com/archledger/plasma-fusion-full-arch/releases/download/candidates'
  grep -qx "PF_FULL_ARCH=''" "$STAMPED" &&
    ok "$SHNAME: a stamp without --full-arch leaves the full profile off on Arch" ||
    bad "$SHNAME: a stamp without --full-arch leaves the full profile off on Arch"
  grep -qx "PF_FULL_ARCH_REPO='$ARCH_LIVE'" "$STAMPED" &&
    ok "$SHNAME: a stamp without --full-arch-repo names the live Arch repository" ||
    bad "$SHNAME: a stamp without --full-arch-repo names the live Arch repository"
  ! grep -q '@PF_' "$STAMPED" &&
    ok "$SHNAME: a stamp leaves no @PF_ placeholder" ||
    bad "$SHNAME: a stamp leaves no @PF_ placeholder"
  STAMPED_ARCH=$CASE/install-stamped-arch.sh
  "$ROOT/packaging/stamp-installer.sh" --copr "44" --ppa stonking --deb "neon testing" --full-arch \
    --full-arch-repo "$ARCH_CAND" "$STAMPED_ARCH" >/dev/null 2>&1
  grep -qx "PF_FULL_ARCH='1'" "$STAMPED_ARCH" 2>/dev/null &&
    ok "$SHNAME: --full-arch turns the full profile on for Arch" ||
    bad "$SHNAME: --full-arch turns the full profile on for Arch"
  grep -qx "PF_FULL_ARCH_REPO='$ARCH_CAND'" "$STAMPED_ARCH" 2>/dev/null &&
    ok "$SHNAME: --full-arch-repo stamps the candidates section and server" ||
    bad "$SHNAME: --full-arch-repo stamps the candidates section and server"
  [ -s "$STAMPED_ARCH" ] && ! grep -q '@PF_' "$STAMPED_ARCH" &&
    ok "$SHNAME: an Arch full stamp leaves no @PF_ placeholder" ||
    bad "$SHNAME: an Arch full stamp leaves no @PF_ placeholder"
  for badrepo in 'Plasma-Fusion=https://example.org/r' '-full=https://example.org/r' '=https://example.org/r' \
    'plasma-fusion-full=http://example.org/r' 'plasma-fusion-full=https://' 'plasma-fusion-full' \
    'plasma-fusion-full=https://example.org/r x' "plasma-fusion-full=https://example.org/r'" \
    'plasma-fusion-full=https://example.org/r|x' 'plasma-fusion-full=https://example.org/$repo' \
    'plasma-fusion-full=https://example.org/r&x'; do
    "$ROOT/packaging/stamp-installer.sh" --copr "44" --ppa stonking --deb "neon testing" --full-arch \
      --full-arch-repo "$badrepo" "$CASE/install-stamped-badrepo.sh" >/dev/null 2>&1
    [ "$?" = 2 ] &&
      ok "$SHNAME: --full-arch-repo refuses '$badrepo' (exit 2)" ||
      bad "$SHNAME: --full-arch-repo refuses '$badrepo' (exit 2)"
  done
  # A stamped copy reads the real os-release: on an Arch host this is the gate itself, elsewhere
  # the channel's refusal. Either way the environment turns nothing on.
  DEV='' SCRIPT=$STAMPED EXTRA_ENV="PLASMA_FUSION_DEV_FULL_ARCH=1 PLASMA_FUSION_DEV_FULL_ARCH_REPO=evil=https://evil.invalid" \
    run "$sh" $AUR -- --full --dry-run
  expect "a stamped copy takes no Arch full gate from the environment" [ "$RC" = 3 ]
  expect "  nor its repository" bash -c '! grep -q evil <<<"$0$1"' "$OUT" "$LOG"
  # A stamped copy stops at the real os-release before any plan off Fedora, but it checks the
  # project's shape before any system check: a copy that took this malformed one from the
  # environment would name it in its refusal on every system the tests run on.
  DEV='' SCRIPT=$STAMPED_FULL EXTRA_ENV="PLASMA_FUSION_DEV_FULL_REPO=evil" run "$sh" $FED -- --full --dry-run
  expect "a stamped copy takes no full project from the environment" bash -c '! grep -q evil <<<"$0$1"' "$OUT" "$LOG"
  # Arch
  osr arch "" "" "" "Arch Linux"
  EXTRA_ENV="$FULLQ" run "$sh" $AUR -- --dry-run
  expect "Arch: no profile question" noq
  run "$sh" $AUR -- --yes
  expect "Arch builds the AUR packages with yay" has_log "yay -S --needed --noconfirm plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry"
  expect "  without sudo around yay" bash -c '! grep -q "^sudo yay" <<<"$0"' "$LOG"
  osr endeavouros arch "" "" "EndeavourOS"
  run "$sh" pacman sudo busctl id -- --yes
  expect "an Arch derivative without a helper gets the makepkg steps" has_out "makepkg -si"
  expect "  exit 3, nothing changed" [ "$RC" = 3 ]
  osr arch "" "" "" "Arch Linux"
  EXTRA_ENV="PLASMA_FUSION_DEV_AUR_SRC=$CASE" run "$sh" pacman sudo makepkg busctl id -- --yes
  expect "a test PKGBUILD is built with makepkg -si" has_log "makepkg -si --noconfirm"
  # The full profile on Arch (Plan C, stage 1). --full there runs only where the release stamps it
  # (--full-arch; test mode: PLASMA_FUSION_DEV_FULL_ARCH=1).
  # full_arch_unstamped_refuses
  run "$sh" $AUR -- --full --dry-run
  expect "--full on Arch without the stamp is refused" [ "$RC" = 3 ]
  expect "  saying the release does not offer it there yet" has_out "does not offer the full profile on Arch yet"
  expect "  with nothing changed" no_change
  # full_arch_derivative_warns: only Arch itself has a lane that tests the full profile
  osr endeavouros arch "" "" "EndeavourOS"
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_ARCH=1" run "$sh" $AUR -- --full --dry-run
  expect "--full on an Arch derivative warns" has_out "no lane has tested"
  expect "  with nothing changed" no_change
  osr arch "" "" "" "Arch Linux"
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_ARCH=1" run "$sh" $AUR -- --full --dry-run
  expect "--full on Arch itself passes the gate" hasnt_out "does not offer the full profile on Arch yet"
  expect "  without the derivative's warning" hasnt_out "no lane has tested"
  # full_arch_plan: a stamped --full plans the check, the record, the key, the section and one
  # pacman transaction, never the stock AUR build or Fedora's swap; it needs no AUR helper. The
  # install itself runs with the real pacman: tools/tests/packages/arch-full-install.sh.
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_ARCH=1" run "$sh" $AUR -- --full --dry-run
  expect "--full on Arch plans one pacman transaction" has_out "sudo pacman -Syu --noconfirm plasma-fusion-full"
  expect "  the Arch plan upgrades the core packages" has_out "the core packages become the full builds"
  expect "  restore keeps the core packages" has_out "the core packages stay installed"
  expect "  checked first in a scratch root" has_out "pacman -Sup plasma-fusion-full, in a scratch root"
  expect "  after the repository's key and section" has_out "[plasma-fusion-full] with Server = https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download"
  expect "  saying what not to answer" has_out 'If pacman -Syu asks "Remove plasma-fusion-full? [y/N]", answer no and wait for a matching set.'
  expect "  noting --full-restore returns to stock KWin" has_out "--full-restore"
  expect "  without claiming no way back yet" hasnt_out "no way back to stock KWin on Arch yet"
  expect "  and not the AUR build or dnf" bash -c '! grep -qE "yay -S|dnf " <<<"$0"' "$OUT"
  expect "  changing nothing in a dry run" no_change
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_ARCH=1" run "$sh" pacman sudo busctl id -- --full --dry-run
  expect "--full on Arch needs no AUR helper" [ "$RC" = 0 ]
  expect "  (no makepkg steps)" hasnt_out "makepkg -si"
  # The repository's SECTION=URL, as --full will write it into pacman.conf.
  for badrepo in 'Plasma=https://example.org/r' 'plasma-fusion-full=http://example.org/r' \
    'plasma-fusion-full=https://example.org/r;reboot' 'plasma-fusion-full'; do
    EXTRA_ENV="PLASMA_FUSION_DEV_FULL_ARCH_REPO=$badrepo" run "$sh" $AUR -- --dry-run
    expect "an Arch repository '$badrepo' that is not SECTION=URL is refused" [ "$RC" = 3 ]
    expect "  naming it" has_out "is not SECTION=URL"
  done
  EXTRA_ENV="PLASMA_FUSION_DEV_FULL_ARCH_REPO=plasma-fusion-full-candidates=file:///srv/full-repo" run "$sh" $AUR -- --dry-run
  expect "a file:// candidates repository is taken" [ "$RC" = 0 ]
  # A full Arch machine: the metapackage installed and kwin-fusion providing kwin, whose pkgver
  # carries the fork's pfN (6.8.4.pf1-157: a full set's pkgrel, 101 or more).
  ARCHFULL="plasma-workspace=6.8.4 plasma-fusion=0.9.1 plasma-fusion-full=0.9.1 kwin-fusion=+6.8.4.pf1-157"
  S68="PLASMA_FUSION_DEV_SERIES=6.8"
  ARCHCONF=$CASE/root/etc/pacman.conf
  ARCHREC=$CASE/root/var/lib/plasma-fusion/full-restore.txt
  plant_arch_conf() { # [SECTION] [SERVER]
    local sec=${1:-plasma-fusion-full}
    local srv=${2:-https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download}
    mkdir -p "$CASE/root/etc" "$CASE/root/etc/pacman.d/gnupg"
    chmod 700 "$CASE/root/etc/pacman.d/gnupg"
    cat >"$ARCHCONF" <<EOF
[options]
# [plasma-fusion-full] comment in options to preserve
HoldPkg = pacman glibc

# [$sec] comment above section to preserve
[$sec]
Server = $srv

[core]
Server = https://mirror.example/core

[extra]
Server = https://mirror.example/extra

[multilib]
# user added later
Server = https://mirror.example/multilib
EOF
  }
  plant_arch_rec() { # [SECTION] [KEY_FP] [SECTION_STATE] [KEY_STATE]
    mkdir -p "$CASE/root/var/lib/plasma-fusion"
    cat >"$ARCHREC" <<EOF
# Plasma Fusion full profile on Arch: the system before install.sh --full (complete=1: it installed)
system=arch
kwin=6.8.4-1
key=${4:-added}
section=${3:-added}
section_name=${1:-plasma-fusion-full}
key_fp=${2:-$TEST_FP}
pacman_conf_backup=$CASE/root/var/lib/plasma-fusion/pacman.conf.bak
complete=1
EOF
    cp "$ARCHCONF" "$CASE/root/var/lib/plasma-fusion/pacman.conf.bak"
  }

  # Stage 2: --full-restore --dry-run on full Arch works anywhere without sudo and prints the 5-step plan
  # naming section_name from full-restore.txt.
  plant_arch_conf plasma-fusion-full-candidates
  plant_arch_rec plasma-fusion-full-candidates "$TEST_FP"
  cp "$ARCHCONF" "$CASE/archconf.snap"
  cp "$ARCHREC" "$CASE/archrec.snap"
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 \
    EXTRA_ENV="WAYLAND_DISPLAY=wayland-0" run "$sh" $AUR -- --full-restore --dry-run
  expect "--full-restore --dry-run on full Arch exits 0" [ "$RC" = 0 ]
  expect "  names section_name from full-restore.txt" has_out "plasma-fusion-full-candidates"
  expect "  plans Step 1 clean chroot build and pkgver check" has_out "clean chroot"
  expect "  mentions pkgver refusal check" has_out "pkgver"
  expect "  mentions Plasma stopped" has_out "Plasma"
  expect "  plans single libalpm transaction" has_out "libalpm"
  expect "  plans ordered cleanup" has_out "full-restore.txt"
  expect "  runs no dnf, yay, or sudo" no_change
  expect "  does not mention dnf or yay" bash -c '! grep -qE "dnf|yay" <<<"$0"' "$OUT"
  expect "  leaves pacman.conf and full-restore.txt untouched" bash -c '[ "$(sha256sum <"$0")" = "$(sha256sum <"$1")" ] && [ "$(sha256sum <"$2")" = "$(sha256sum <"$3")" ]' "$ARCHCONF" "$CASE/archconf.snap" "$ARCHREC" "$CASE/archrec.snap"

  # Stage 2: --full-restore inside a graphical session refuses exit 3 BEFORE consent()/sudo and changes nothing.
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 \
    EXTRA_ENV="WAYLAND_DISPLAY=wayland-0" run "$sh" $AUR -- --full-restore
  expect "--full-restore in graphical Wayland session without --yes refuses exit 3" [ "$RC" = 3 ]
  expect "  saying to run from a TTY or SSH" has_out "TTY"
  expect "  without calling consent or sudo" no_change
  expect "  and leaves pacman.conf untouched" same_file "$ARCHCONF" "$CASE/archconf.snap"
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 \
    EXTRA_ENV="WAYLAND_DISPLAY=wayland-0" run "$sh" $AUR -- --full-restore --yes
  expect "--full-restore in graphical Wayland session with --yes refuses exit 3" [ "$RC" = 3 ]
  expect "  saying to run from a TTY or SSH" has_out "TTY"
  expect "  with nothing changed" no_change
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 \
    EXTRA_ENV="DISPLAY=:0" run "$sh" $AUR -- --full-restore --yes
  expect "--full-restore in graphical X11 session refuses exit 3" [ "$RC" = 3 ]
  expect "  saying to run from a TTY or SSH" has_out "TTY"
  expect "  with nothing changed" no_change
  cat >"$CASE/plasma-running-check" <<'EOF'
#!/bin/sh
exit 0
EOF
  chmod +x "$CASE/plasma-running-check"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL \
    EXTRA_ENV="WAYLAND_DISPLAY=wayland-0 PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK=$CASE/plasma-running-check" \
    run "$sh" $AUR -- --full-restore
  expect "--full-restore with WAYLAND_DISPLAY and running Plasma refuses exit 3 even without XDG_CURRENT_DESKTOP" [ "$RC" = 3 ]
  expect "  saying to run from a TTY or SSH" has_out "TTY"
  expect "  with nothing changed" no_change

  # Full-Arch uninstall works from a TTY or Plasma without staging the stock packages.
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL \
    run "$sh" $AUR -- uninstall --dry-run
  expect "full-Arch uninstall --dry-run from TTY/SSH exits 0" [ "$RC" = 0 ]
  expect "  plans single libalpm transaction" has_out "libalpm"
  expect "  does not plan an AUR build" hasnt_out "clean chroot"
  expect "  asks for no sudo" no_change
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 \
    EXTRA_ENV="WAYLAND_DISPLAY=wayland-0" run "$sh" $AUR -- uninstall --dry-run
  expect "full-Arch uninstall --dry-run inside Plasma exits 0" [ "$RC" = 0 ]
  expect "  asks for no sudo" no_change

  # Stage 2: full-Arch uninstall pre-consent refusals (graphical session, and missing --package-only with plasma-fusion).
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 \
    EXTRA_ENV="WAYLAND_DISPLAY=wayland-0" run "$sh" $AUR -- uninstall --package-only
  expect "full-Arch uninstall inside graphical session refuses exit 3 before consent/sudo" [ "$RC" = 3 ]
  expect "  saying to run from a TTY or SSH" has_out "TTY"
  expect "  changing nothing (no plasma-fusion restore, no sudo)" no_change
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL \
    run "$sh" $AUR -- uninstall --yes
  expect "full-Arch uninstall without --package-only when plasma-fusion installed refuses exit 3" [ "$RC" = 3 ]
  expect "  advising plasma-fusion restore first" has_out "plasma-fusion restore"
  expect "  with no plasma-fusion restore or sudo called" no_change
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL \
    run "$sh" $AUR -- uninstall
  expect "full-Arch uninstall without --package-only or --yes refuses exit 3 before consent" [ "$RC" = 3 ]
  expect "  advising --package-only" has_out "--package-only"
  expect "  with nothing changed" no_change

  # Stage 2: full-Arch uninstall with kwin-fusion alone (no plasma-fusion) does NOT refuse for missing --package-only on TTY/SSH.
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS="plasma-workspace=6.8.4 kwin-fusion=+6.8.4.pf1-157" \
    run "$sh" $AUR -- uninstall
  expect "full-Arch uninstall with kwin-fusion alone does not refuse for missing --package-only" [ "$RC" = 1 ]
  expect "  reaching consent instead (no TTY)" has_out "no terminal to ask in"
  expect "  before sudo" no_change

  # Build a fake restore helper + build hook for non-root Stage 2 tests.
  cat >"$CASE/fake-build-hook" <<'EOF'
#!/bin/sh
set -eu
conf='' stage='' manifest='' aur_src=''
while [ $# -gt 0 ]; do
  case $1 in
    --conf) conf=$2; shift ;;
    --stage) stage=$2; shift ;;
    --manifest) manifest=$2; shift ;;
    --aur-src) aur_src=$2; shift ;;
  esac
  shift
done
printf 'build-hook conf=%s stage=%s\n' "$conf" "$stage" >>"$FAKE_LOG"
mkdir -p "$stage"
core_pkgs="plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry"
sha=$(printf '%064d' 1 | tr '0' 'a')
{
  printf 'repo\tcore\t%s\n' "$sha"
  printf 'repo\textra\t%s\n' "$sha"
  printf 'repo\tmultilib\t%s\n' "$sha"
  printf 'kwin_repo\textra\n'
  printf 'kwin_ver\t6.9.0-1\n'
} >"$manifest"
work=$(mktemp -d)
for p in $core_pkgs; do
  rm -rf "$work/pkg" && mkdir -p "$work/pkg"
  printf 'pkgname = %s\npkgbase = plasma-fusion\npkgver = %s\narch = any\n' "$p" "${FAKE_BUILD_PKGVER:-0.9.1-1}" >"$work/pkg/.PKGINFO"
  if [ "$p" = plasma-fusion-navigation ]; then
    mkdir -p "$work/pkg/usr/share/plasma-fusion/built-against"
    printf '%b' "${FAKE_NAV_CONTENT:-kwin=6.9.0\n}" >"$work/pkg/usr/share/plasma-fusion/built-against/navigation"
    tar -czf "$stage/$p-0.9.1-1-any.pkg.tar.gz" -C "$work/pkg" .PKGINFO usr
  else
    tar -czf "$stage/$p-0.9.1-1-any.pkg.tar.gz" -C "$work/pkg" .PKGINFO
  fi
done
rm -rf "$work"
EOF
  cat >"$CASE/fake-restore-helper" <<'EOF'
#!/bin/sh
set -eu
printf 'pf-arch-restore %s\n' "$*" >>"$FAKE_LOG"
if [ -n "${FAKE_HELPER_RC:-}" ] && [ "$FAKE_HELPER_RC" != 0 ]; then
  exit "$FAKE_HELPER_RC"
fi
if [ -n "${FAKE_BIN:-}" ]; then
  if [ "${1:-}" = "--mode" ] && [ "${2:-}" = uninstall ]; then
    printf '%s\n' "plasma-workspace=6.8.4 kwin=6.9.0" >"$FAKE_BIN/restored-versions"
  else
    printf '%s\n' "plasma-workspace=6.8.4 kwin=6.9.0 plasma-fusion=0.9.1 plasma-fusion-decoration=0.9.1 plasma-fusion-settings=0.9.1 plasma-fusion-navigation=0.9.1 plasma-fusion-quicklook=0.9.1 plasma-fusion-copytext=0.9.1 plasma-fusion-style=0.9.1 plasma-fusion-launcherentry=0.9.1" >"$FAKE_BIN/restored-versions"
    if [ -n "${FAKE_ROOT:-}" ]; then
      mkdir -p "$FAKE_ROOT/usr/share/plasma-fusion/built-against"
      printf 'kwin=6.9.0\n' >"$FAKE_ROOT/usr/share/plasma-fusion/built-against/navigation"
    fi
  fi
  : >"$FAKE_BIN/restored-provides"
fi
exit 0
EOF
  cat >"$CASE/fake-stop-hook" <<'EOF'
#!/bin/sh
printf 'stop-hook\n' >>"$FAKE_LOG"
rm -f "$CASE_STOP_FLAG"
exit 0
EOF
  chmod +x "$CASE/fake-build-hook" "$CASE/fake-restore-helper" "$CASE/fake-stop-hook"

  # kwin-fusion alone uninstall succeeds on TTY/SSH without --package-only.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS="plasma-workspace=6.8.4 kwin-fusion=+6.8.4.pf1-157" \
    EXTRA_ENV="PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
    run "$sh" $AUR -- uninstall --yes
  expect "full-Arch uninstall with kwin-fusion alone succeeds without --package-only" [ "$RC" = 0 ]
  expect "  invoking pf-arch-restore --mode uninstall" has_log "pf-arch-restore --mode uninstall"
  expect "  removing [plasma-fusion-full] from pacman.conf" bash -c '! grep -q "^\[plasma-fusion-full\]" "$0"' "$ARCHCONF"
  expect "  removing full-restore.txt last" [ ! -e "$ARCHREC" ]

  # Stage 2: --full-restore on stock Arch with readable absent record and non-Arch record exits 0 ("nothing to do").
  rm -rf "$CASE/root/var/lib/plasma-fusion"
  VERSIONS="plasma-workspace=6.8.4 kwin=6.8.4 plasma-fusion=0.9.1" KWIN_RUNNING=6.8.4 run "$sh" $AUR -- --full-restore --yes
  expect "--full-restore on stock Arch with absent record is nothing to do" [ "$RC" = 0 ]
  expect "  saying nothing to do" has_out "nothing to do"
  expect "  changing nothing" no_change
  mkdir -p "$CASE/root/var/lib/plasma-fusion"
  printf 'fedora=44\nkwin=6.8.4-1.fc44\n' >"$ARCHREC"
  VERSIONS="plasma-workspace=6.8.4 kwin=6.8.4 plasma-fusion=0.9.1" KWIN_RUNNING=6.8.4 run "$sh" $AUR -- --full-restore --yes
  expect "--full-restore on stock Arch with non-Arch record is nothing to do" [ "$RC" = 0 ]
  expect "  changing nothing" no_change
  rm -rf "$CASE/root/var/lib/plasma-fusion"

  # Stage 2: 0700 hidden /var/lib/plasma-fusion on stock Arch (--dry-run no sudo, and pending/broken state on real run).
  if [ "$(id -u)" = 0 ]; then
    echo "SKIP $SHNAME: Arch 0700 hidden record checks (the tests run as root)"
  else
    RECDIR=$CASE/root/var/lib/plasma-fusion
    plant_arch_conf plasma-fusion-full
    plant_arch_rec plasma-fusion-full "$TEST_FP"
    chmod 000 "$RECDIR"
    VERSIONS="plasma-workspace=6.8.4 kwin=6.8.4" KWIN_RUNNING=6.8.4 \
      run "$sh" $AUR -- --full-restore --dry-run
    expect "hidden 0700 /var/lib/plasma-fusion on stock Arch --full-restore --dry-run exits 0" [ "$RC" = 0 ]
    expect "  printing root-only note" has_out "root-only"
    expect "  without calling sudo" no_change
    VERSIONS="plasma-workspace=6.8.4 kwin=6.8.4" KWIN_RUNNING=6.8.4 \
      run "$sh" $AUR -- uninstall --dry-run
    expect "hidden 0700 /var/lib/plasma-fusion on stock Arch uninstall --dry-run exits 0 without sudo" bash -c '[ "$1" = 0 ] && ! grep -q "^sudo " <<<"$0"' "$LOG" "$RC"
    # Post-removal missing-kwin state under 0700 directory must report recovery state (exit 1) and keep record.
    SESSION='' EXTRA_ENV="FAKE_ROOT_DIR=$RECDIR" VERSIONS="plasma-workspace=6.8.4" \
      run "$sh" $AUR -- --full-restore --yes
    expect "hidden 0700 record with missing kwin refuses nothing-to-do and exits 1" [ "$RC" = 1 ]
    expect "  without claiming nothing to do" hasnt_out "nothing to do"
    expect "  naming missing kwin / recovery" has_out "kwin"
    chmod 755 "$RECDIR"
    expect "  and keeps full-restore.txt" [ -s "$ARCHREC" ]
    chmod 000 "$RECDIR"
    SESSION='' EXTRA_ENV="FAKE_ROOT_DIR=$RECDIR FAKE_SUDO_NO_CAT=1" VERSIONS="plasma-workspace=6.8.4 kwin=6.8.4" \
      run "$sh" $AUR -- --full-restore --yes
    expect "hidden 0700 record that sudo cannot read stops exit 1" [ "$RC" = 1 ]
    expect "  saying could not read the restore record" has_out "could not read the restore record"
    expect "  without deleting or editing config/key" bash -c '! grep -qE "^sudo (rm|tee|mv|cp|pacman-key) " <<<"$0"' "$LOG"
    chmod 755 "$RECDIR"
    expect "  keeping full-restore.txt intact" [ -s "$ARCHREC" ]
    rm -f "$ARCHREC"
    chmod 000 "$RECDIR"
    SESSION='' EXTRA_ENV="FAKE_ROOT_DIR=$RECDIR" VERSIONS="plasma-workspace=6.8.4 kwin=6.8.4" \
      run "$sh" $AUR -- --full-restore --yes
    expect "hidden 0700 directory without record exits 0 nothing to do" [ "$RC" = 0 ]
    expect "  saying nothing to do" has_out "nothing to do"
    chmod 755 "$RECDIR"
  fi

  # Stage 2: Step 5 in-place section removal + keyring cleanup + record deletion last (end-to-end).
  cat >"$CASE/plasma-toggle-check" <<'EOF'
#!/bin/sh
[ -e "$CASE_STOP_FLAG" ] && exit 0
exit 1
EOF
  chmod +x "$CASE/plasma-toggle-check"
  ARCHFULL2="plasma-workspace=6.8.4 plasma-fusion=+0.9.1-157 plasma-fusion-decoration=+0.9.1-157 plasma-fusion-settings=+0.9.1-157 plasma-fusion-navigation=+0.9.1-157 plasma-fusion-quicklook=+0.9.1-157 plasma-fusion-copytext=+0.9.1-157 plasma-fusion-style=+0.9.1-157 plasma-fusion-launcherentry=+0.9.1-157 plasma-fusion-full=+0.9.1-157 kwin-fusion=+6.8.4.pf1-157"
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  cp "$ARCHCONF" "$CASE/archconf.before_oldpv"
  : >"$CASE/plasma-running-flag"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="CASE_STOP_FLAG=$CASE/plasma-running-flag FAKE_BUILD_PKGVER=0.9.0-1 PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK=$CASE/plasma-toggle-check PLASMA_FUSION_DEV_ARCH_STOP_HOOK=$CASE/fake-stop-hook" \
    run "$sh" $AUR -- --full-restore --yes
  expect "older staged AUR pkgver (0.9.0-1 < 0.9.1-157) refuses exit 3 before Plasma stop" [ "$RC" = 3 ]
  expect "  naming the older package" has_out "staged AUR stock packages are older"
  expect "  leaving Plasma running flag untouched" [ -e "$CASE/plasma-running-flag" ]
  expect "  without stopping Plasma or invoking pf-arch-restore" bash -c '! grep -qE "^(stop-hook$|pf-arch-restore )" <<<"$0"' "$LOG"
  expect "  keeping pacman.conf and full-restore.txt untouched" bash -c '[ "$(sha256sum <"$0")" = "$(sha256sum <"$1")" ] && [ -s "$2" ]' "$ARCHCONF" "$CASE/archconf.before_oldpv" "$ARCHREC"

  ARCH_GPG=$CASE/root/etc/pacman.d/gnupg
  rm -rf "$ARCH_GPG" && mkdir -p "$ARCH_GPG" && chmod 700 "$ARCH_GPG"
  gpg --homedir "$ARCH_GPG" --batch --import "$BASE/test-key.asc" >/dev/null 2>&1
  printf '0\n' >"$CASE/plasma-state"
  : >"$CASE/plasma-running-flag"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="CASE_STOP_FLAG=$CASE/plasma-running-flag FAKE_GPGDIR=$ARCH_GPG PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK=$CASE/plasma-toggle-check PLASMA_FUSION_DEV_ARCH_STOP_HOOK=$CASE/fake-stop-hook" \
    run "$sh" $AUR -- --full-restore --yes
  expect "end-to-end --full-restore with Step 5 cleanup exits 0" [ "$RC" = 0 ]
  expect "  Arch restore keeps the core packages" has_out "Plasma Fusion now runs on stock KWin (the core packages stay installed)"
  expect "  stopped Plasma via hook" has_log "stop-hook"
  expect "  removed [plasma-fusion-full] section" bash -c '! grep -q "^\[plasma-fusion-full\]" "$0"' "$ARCHCONF"
  expect "  preserved # [plasma-fusion-full] comments" bash -c 'grep -qF "# [plasma-fusion-full] comment in options to preserve" "$0" && grep -qF "# [plasma-fusion-full] comment above section to preserve" "$0"' "$ARCHCONF"
  expect "  preserved later [multilib] user edits" bash -c 'grep -q "^\[multilib\]" "$0" && grep -qF "# user added later" "$0"' "$ARCHCONF"
  expect "  deleted repository key from keyring" bash -c '! gpg --homedir "$0" --batch --list-keys "$1" >/dev/null 2>&1' "$ARCH_GPG" "$TEST_FP"
  expect "  deleted backup and full-restore.txt last" bash -c '[ ! -e "$0" ] && [ ! -e "$1" ]' "$ARCHREC" "$CASE/root/var/lib/plasma-fusion/pacman.conf.bak"
  rm -rf "$CASE/root/usr/share/plasma-fusion"

  # Stage 2: Step 5 aborts untouched when pacman-conf --repo-list differs from expected.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  cp "$ARCHCONF" "$CASE/archconf.before_bad"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_REPO_LIST_BAD=1 PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
    run "$sh" $AUR -- --full-restore --yes
  expect "Step 5 aborts exit 1 when pacman-conf --repo-list differs from expected" [ "$RC" = 1 ]
  expect "  leaving /etc/pacman.conf completely untouched" same_file "$ARCHCONF" "$CASE/archconf.before_bad"
  expect "  keeping full-restore.txt intact" [ -s "$ARCHREC" ]

  # Stage 2: pf-arch-restore exit 4 (snapshot drift) maps to install.sh exit 3 (refused).
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_HELPER_RC=4 PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
    run "$sh" $AUR -- --full-restore --yes
  expect "pf-arch-restore exit 4 maps to install.sh exit 3" [ "$RC" = 3 ]
  expect "  distinguishing unchanged packages from host state" has_out "no packages were changed"
  expect "  keeping pacman.conf and full-restore.txt intact" bash -c '[ "$(sha256sum <"$0")" = "$(sha256sum <"$1")" ] && [ -s "$2" ]' "$ARCHCONF" "$CASE/archconf.before_bad" "$ARCHREC"

  # Stage 2: arch_stop_plasma stops active display managers even with no Plasma process running,
  # while leaving getty@tty1.service untouched on a plain text TTY1 session.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  printf '1 1000 tester tty1\n' >"$CASE/lc-sessions"
  printf 'Type=tty\nDesktop=\nTTY=tty1\nClass=user\n' >"$CASE/lc-info"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_ACTIVE_DMS=sddm.service,getty@tty1.service FAKE_LOGINCTL_SESSIONS_FILE=$CASE/lc-sessions FAKE_LOGINCTL_INFO_FILE=$CASE/lc-info PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
    run "$sh" $AUR -- --full-restore --yes
  expect "idle active sddm.service is stopped even without Plasma processes" \
    bash -c '[ "$1" = 0 ] && grep -qx "systemctl stop sddm.service" <<<"$0"' "$LOG" "$RC"
  expect "  leaving getty@tty1.service untouched for plain text TTY1" \
    bash -c '! grep -q "getty@tty1.service" <<<"$0"' "$LOG"
  expect "  without touching per-user Plasma systemd units when no Plasma runs" \
    bash -c '! grep -q -- "--machine=" <<<"$0"' "$LOG"
  rm -f "$CASE/lc-sessions" "$CASE/lc-info"

  # Stage 2: arch_stop_plasma stops Plasma 6 systemd --user units individually for KDE session and
  # ps owners (preserving >8-char usernames) and continues past unloaded units like plasma-kwin_x11.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  printf '2 1000 tester tty2\n' >"$CASE/lc-sessions"
  printf 'Type=wayland\nDesktop=KDE\nTTY=tty2\nClass=user\nName=tester\n' >"$CASE/lc-info"
  printf 'tester kwin_wayland\narchlinuxuser plasmashell\notheruser bash\n' >"$CASE/ps-out"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_PLASMA_PROCS=1 FAKE_PS_FILE=$CASE/ps-out FAKE_UNLOADED_UNITS=plasma-kwin_x11.service FAKE_PGREP_CLEAR_ON_UNIT=archlinuxuser:plasma-plasmashell.service FAKE_LOGINCTL_SESSIONS_FILE=$CASE/lc-sessions FAKE_LOGINCTL_INFO_FILE=$CASE/lc-info PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
    run "$sh" $AUR -- --full-restore --yes
  expect "arch_stop_plasma stops Plasma 6 systemd --user units individually and completes restore" \
    bash -c '[ "$1" = 0 ] && grep -qx "systemctl --machine=tester@.host --user stop graphical-session.target" <<<"$0" && grep -qx "systemctl --machine=archlinuxuser@.host --user stop plasma-plasmashell.service" <<<"$0" && ! grep -q "otheruser@.host" <<<"$0"' "$LOG" "$RC"
  rm -f "$CASE/lc-sessions" "$CASE/lc-info" "$CASE/ps-out"

  # Stage 2: clean chroot and minimal compiler chroot keep pacman CacheDir on /var/tmp disk (not /tmp).
  mkdir -p "$CASE/aur-cache-test"
  cat >"$CASE/aur-cache-test/PKGBUILD" <<'EOF'
pkgbase=plasma-fusion
pkgname=(plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry)
makedepends=()
EOF
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_PACMAN_SY_LOG_CONF=1 PLASMA_FUSION_DEV_AUR_SRC=$CASE/aur-cache-test" \
    run "$sh" $AUR chroot -- --full-restore --yes
  expect "clean chroot pacman CacheDir uses /var/tmp/pf-arch-chroot.*/var/cache/pacman/pkg/" \
    bash -c 'grep -qE "^chroot-cachedir /var/tmp/pf-arch-chroot\.[^/]+/var/cache/pacman/pkg/$" <<<"$0"' "$LOG"
  printf 'int main(void){return 0;}\n' >"$CASE/dummy-restore.c"
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_PACMAN_SY_LOG_CONF=1 PLASMA_FUSION_DEV_ARCH_RESTORE_SRC=$CASE/dummy-restore.c" \
    run "$sh" $AUR -- uninstall --package-only --yes
  expect "minimal compiler chroot pacman CacheDir uses /var/tmp/pf-arch-chroot.*/var/cache/pacman/pkg/" \
    bash -c 'grep -qE "^chroot-cachedir /var/tmp/pf-arch-chroot\.[^/]+/var/cache/pacman/pkg/$" <<<"$0"' "$LOG"

  # Runtime-compiled root C helpers (arch-full-restore.c and ns-chroot.c) pass standard GCC
  # hardening flags on host and chroot build paths.
  has_hardening_flags() {
    local flat
    flat=$(printf '%s' "$1" | tr '\n' ' ' | tr -s ' ')
    grep -qF -- '-U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3' <<<"$flat" &&
      grep -qF -- '-fstack-protector-strong' <<<"$flat" &&
      grep -qF -- '-fstack-clash-protection' <<<"$flat" &&
      grep -qF -- '-fPIE -pie' <<<"$flat" &&
      grep -qF -- '-Wl,-z,relro,-z,now' <<<"$flat"
  }
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_GCC_RC=1 PLASMA_FUSION_DEV_ARCH_RESTORE_SRC=$CASE/dummy-restore.c" \
    run "$sh" $AUR gcc -- uninstall --package-only --yes
  expect "host gcc compiles arch-full-restore.c with hardening flags" \
    bash -c 'grep -qE "^gcc .*dummy-restore\.c" <<<"$0"' "$LOG"
  expect "  passing all hardening flags to host gcc" has_hardening_flags "$LOG"

  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_CHROOT_LOG=1 FAKE_CHROOT_GCC_RC=1 PLASMA_FUSION_DEV_ARCH_RESTORE_SRC=$CASE/dummy-restore.c" \
    run "$sh" $AUR chroot mount umount -- uninstall --package-only --yes
  expect "chroot bind-mount gcc compiles arch-full-restore.c with hardening flags" \
    bash -c 'grep -qE "^chroot .* /usr/bin/gcc .* /in/arch-full-restore\.c" <<<"$0"' "$LOG"
  expect "  passing all hardening flags to chroot bind-mount gcc" has_hardening_flags "$LOG"

  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_UNSHARE_RC=1 PLASMA_FUSION_DEV_ARCH_RESTORE_SRC=$CASE/dummy-restore.c" \
    run "$sh" $AUR chroot unshare -- uninstall --package-only --yes
  expect "chroot unshare gcc compiles arch-full-restore.c with hardening flags" \
    bash -c 'flat=$(printf "%s" "$0" | tr "\n" " "); grep -qE "unshare .*/usr/bin/gcc .*/in/arch-full-restore\.c" <<<"$flat"' "$LOG"
  expect "  passing all hardening flags to chroot unshare gcc" has_hardening_flags "$LOG"

  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_CHROOT_BOOTSTRAP=1 FAKE_CHROOT_LOG=1 FAKE_GCC_RC=1 PLASMA_FUSION_DEV_AUR_SRC=$CASE/aur-cache-test" \
    run "$sh" $AUR chroot unshare gcc -- --full-restore --yes
  expect "host gcc compiles ns-chroot.c with hardening flags" \
    bash -c 'grep -qE "^gcc .*ns-chroot\.c" <<<"$0"' "$LOG"
  expect "  passing all hardening flags to host gcc for ns-chroot.c" has_hardening_flags "$LOG"

  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_CHROOT_BOOTSTRAP=1 FAKE_CHROOT_LOG=1 FAKE_UNSHARE_RC=1 PLASMA_FUSION_DEV_AUR_SRC=$CASE/aur-cache-test" \
    run "$sh" $AUR chroot unshare -- --full-restore --yes
  expect "chroot unshare gcc compiles ns-chroot.c with hardening flags" \
    bash -c 'grep -qE "^unshare .* /usr/bin/gcc .*/in/ns-chroot\.c" <<<"$0"' "$LOG"
  expect "  passing all hardening flags to chroot unshare gcc for ns-chroot.c" has_hardening_flags "$LOG"

  # An older installed 7-package arch-full-restore.c (lacking plasma-fusion-launcherentry) must
  # not be compiled for the expanded 8-package set; install.sh must fetch and compile the
  # authenticated release-matched arch-full-restore.c instead, and refuse before stopping Plasma
  # if no compatible helper exists.
  _rel_restore=$BASE/rel-arch-restore-helper
  rm -rf "$_rel_restore" && mkdir -p "$_rel_restore"
  cat >"$_rel_restore/arch-full-restore.c" <<'EOF'
static const char *pkgs[] = {
  "plasma-fusion", "plasma-fusion-decoration", "plasma-fusion-settings",
  "plasma-fusion-navigation", "plasma-fusion-quicklook", "plasma-fusion-copytext",
  "plasma-fusion-style", "plasma-fusion-launcherentry"
};
int main(void) { return 0; }
EOF
  (cd "$_rel_restore" && sha256sum arch-full-restore.c >SHA256SUMS)
  gpg --batch --yes --armor --local-user "$TEST_FP" --detach-sign -o "$_rel_restore/SHA256SUMS.asc" "$_rel_restore/SHA256SUMS"
  mkdir -p "$CASE/root/usr/share/plasma-fusion/tools/system"
  cat >"$CASE/root/usr/share/plasma-fusion/tools/system/arch-full-restore.c" <<'EOF'
static const char *pkgs[] = {
  "plasma-fusion", "plasma-fusion-decoration", "plasma-fusion-settings",
  "plasma-fusion-navigation", "plasma-fusion-quicklook", "plasma-fusion-copytext",
  "plasma-fusion-style"
};
int main(void) { return 0; }
EOF
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    RELEASE="$_rel_restore" EXTRA_ENV="FAKE_GCC_RC=1" \
    run "$sh" $AUR gcc -- uninstall --package-only --yes
  expect "old installed 7-pkg arch-full-restore.c is skipped for release-matched helper" \
    bash -c '! grep -qF "/usr/share/plasma-fusion/tools/system/arch-full-restore.c" <<<"$0" && grep -qE "^gcc .*arch-full-restore\.c" <<<"$0"' "$LOG"

  cp "$_rel_restore/arch-full-restore.c" "$CASE/root/usr/share/plasma-fusion/tools/system/arch-full-restore.c"
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_GCC_RC=1" \
    run "$sh" $AUR gcc -- uninstall --package-only --yes
  expect "compatible installed 8-pkg arch-full-restore.c is reused locally" \
    bash -c 'grep -qE "^gcc .*/usr/share/plasma-fusion/tools/system/arch-full-restore\.c" <<<"$0"' "$LOG"

  _rel_stale=$BASE/rel-arch-restore-stale
  rm -rf "$_rel_stale" && mkdir -p "$_rel_stale"
  cat >"$_rel_stale/arch-full-restore.c" <<'EOF'
static const char *pkgs[] = {
  "plasma-fusion", "plasma-fusion-decoration", "plasma-fusion-settings",
  "plasma-fusion-navigation", "plasma-fusion-quicklook", "plasma-fusion-copytext",
  "plasma-fusion-style"
};
int main(void) { return 0; }
EOF
  (cd "$_rel_stale" && sha256sum arch-full-restore.c >SHA256SUMS)
  gpg --batch --yes --armor --local-user "$TEST_FP" --detach-sign -o "$_rel_stale/SHA256SUMS.asc" "$_rel_stale/SHA256SUMS"
  cp "$_rel_stale/arch-full-restore.c" "$CASE/root/usr/share/plasma-fusion/tools/system/arch-full-restore.c"
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    RELEASE="$_rel_stale" EXTRA_ENV="FAKE_ACTIVE_DMS=sddm.service" \
    run "$sh" $AUR gcc systemctl -- uninstall --package-only --yes
  expect "incompatible release arch-full-restore.c aborts before stopping Plasma" \
    bash -c '[ "$1" = 1 ] && ! grep -q "^systemctl stop" <<<"$0"' "$LOG" "$RC"
  rm -rf "$CASE/root/usr/share/plasma-fusion/tools/system/arch-full-restore.c" "$_rel_restore" "$_rel_stale"

  rm -rf "$CASE/aur-cache-test" "$CASE/dummy-restore.c"

  # Stage 2 security: --full-restore authenticates PKGBUILD from the GPG-signed release tarball
  # (never fetching unauthenticated aur.archlinux.org snapshots), extracts only PKGBUILD, and
  # rejects tampered tarballs, missing signatures, install= scriptlets, and pkgver mismatches.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 RELEASE=$BASE/rel-arch-good \
    EXTRA_ENV="FAKE_PACMAN_SY_LOG_CONF=1" \
    run "$sh" $AUR chroot curl -- --full-restore --yes
  expect "Arch --full-restore fetches PKGBUILD from GPG-signed release tarball (never AUR)" \
    bash -c 'grep -qF "signature verified" <<<"$0" && grep -qF "plasma-fusion-'"$V"'.tar.gz" <<<"$1" && ! grep -qF "aur.archlinux.org" <<<"$0$1"' "$OUT" "$LOG"
  expect "  passing PKGBUILD verification into clean chroot bootstrap" \
    bash -c 'grep -qE "^chroot-cachedir /var/tmp/pf-arch-chroot\.[^/]+/var/cache/pacman/pkg/$" <<<"$0"' "$LOG"

  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 RELEASE=$BASE/rel-arch-tampered \
    EXTRA_ENV="FAKE_PACMAN_SY_LOG_CONF=1" \
    run "$sh" $AUR chroot curl -- --full-restore --yes
  expect "Arch --full-restore rejects tampered release tarball before chroot" \
    bash -c '[ "$1" = 1 ] && grep -qF "checksum mismatch" <<<"$0" && ! grep -q "^chroot-cachedir " <<<"$2"' "$OUT" "$RC" "$LOG"

  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 RELEASE=$BASE/rel-arch-unsigned \
    EXTRA_ENV="FAKE_PACMAN_SY_LOG_CONF=1" \
    run "$sh" $AUR chroot curl -- --full-restore --yes
  expect "Arch --full-restore rejects unsigned SHA256SUMS before chroot" \
    bash -c '[ "$1" = 1 ] && grep -qF "SHA256SUMS.asc is missing" <<<"$0" && ! grep -q "^chroot-cachedir " <<<"$2"' "$OUT" "$RC" "$LOG"

  for _bad_rel in rel-arch-install-eq rel-arch-install-plus; do
    plant_arch_conf plasma-fusion-full
    plant_arch_rec plasma-fusion-full "$TEST_FP"
    SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 RELEASE=$BASE/$_bad_rel \
      EXTRA_ENV="FAKE_PACMAN_SY_LOG_CONF=1" \
      run "$sh" $AUR chroot curl -- --full-restore --yes
    expect "Arch --full-restore rejects PKGBUILD with install= scriptlet ($_bad_rel)" \
      bash -c '[ "$1" = 1 ] && grep -qF "install= scriptlet" <<<"$0" && ! grep -q "^chroot-cachedir " <<<"$2"' "$OUT" "$RC" "$LOG"
  done

  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 RELEASE=$BASE/rel-arch-badver \
    EXTRA_ENV="FAKE_PACMAN_SY_LOG_CONF=1" \
    run "$sh" $AUR chroot curl -- --full-restore --yes
  expect "Arch --full-restore rejects release PKGBUILD with wrong pkgver" \
    bash -c '[ "$1" = 1 ] && grep -qF "does not match release version" <<<"$0" && ! grep -q "^chroot-cachedir " <<<"$2"' "$OUT" "$RC" "$LOG"

  mkdir -p "$CASE/aur-bad-install"
  printf '%s\ninstall=evil.install\n' "$ARCH_PB_BASE" >"$CASE/aur-bad-install/PKGBUILD"
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_PACMAN_SY_LOG_CONF=1 PLASMA_FUSION_DEV_AUR_SRC=$CASE/aur-bad-install" \
    run "$sh" $AUR chroot -- --full-restore --yes
  expect "Arch --full-restore rejects DEV_AUR_SRC PKGBUILD with install= scriptlet" \
    bash -c '[ "$1" = 1 ] && grep -qF "install= scriptlet" <<<"$0" && ! grep -q "^chroot-cachedir " <<<"$2"' "$OUT" "$RC" "$LOG"
  rm -rf "$CASE/aur-bad-install"

  # Arch --full must refuse when a completed Arch restore record (complete=1) is still pending
  # cleanup on a stock system, so installer ownership of the section and key is never overwritten.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  cp "$ARCHCONF" "$CASE/archconf.pending_full"
  cp "$ARCHREC" "$CASE/archrec.pending_full"
  VERSIONS="plasma-workspace=6.8.4 kwin=6.8.4" KWIN_RUNNING=6.8.4 \
    EXTRA_ENV="$S68 PLASMA_FUSION_DEV_FULL_ARCH=1" run "$sh" $AUR -- --full --yes
  expect "Arch --full refuses exit 3 when a completed restore record is pending cleanup" \
    bash -c '[ "$1" = 3 ] && grep -qF -- "--full-restore" <<<"$0" && grep -qF "uninstall" <<<"$0"' "$OUT" "$RC"
  expect "  leaving pacman.conf and full-restore.txt untouched" \
    bash -c '[ "$(sha256sum <"$0")" = "$(sha256sum <"$1")" ] && [ "$(sha256sum <"$2")" = "$(sha256sum <"$3")" ]' "$ARCHCONF" "$CASE/archconf.pending_full" "$ARCHREC" "$CASE/archrec.pending_full"
  expect "  without touching pacman-key or running pacman -Syu" \
    bash -c '! grep -qE "^(pacman-key |sudo pacman -Syu|pacman -Syu)" <<<"$0"' "$LOG"
  rm -f "$CASE/archconf.pending_full" "$CASE/archrec.pending_full"

  # Stage 2: Step 5 concurrent pacman.conf edit, Server mismatch, sync DB rm failure, and gpg inspection errors preserve full-restore.txt.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" \
    EXTRA_ENV="FAKE_EDIT_CONF_ON_TEE=$ARCHCONF" run "$sh" $AUR -- --full-restore --yes
  expect "Step 5 concurrent pacman.conf edit keeps section and full-restore.txt" \
    bash -c '[ "$1" = 1 ] && grep -qF "changed concurrently" <<<"$0" && grep -q "^\[plasma-fusion-full\]" "$2" && grep -qF "# concurrent edit" "$2" && [ -s "$3" ]' "$OUT" "$RC" "$ARCHCONF" "$ARCHREC"

  plant_arch_conf plasma-fusion-full https://mirror.example/unrelated
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  cp "$ARCHCONF" "$CASE/archconf.before_mismatch"
  SESSION='' VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" run "$sh" $AUR -- --full-restore --yes
  expect "Step 5 refuses deleting recorded section when live Server is non-full" \
    bash -c '[ "$1" = 1 ] && grep -qF "does not point to a Plasma Fusion full repository" <<<"$0" && [ -s "$2" ]' "$OUT" "$RC" "$ARCHREC"
  expect "  leaving pacman.conf untouched" same_file "$ARCHCONF" "$CASE/archconf.before_mismatch"
  rm -f "$CASE/archconf.before_mismatch"

  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full-candidates "$TEST_FP"
  mkdir -p "$CASE/root/var/lib/pacman/sync"
  : >"$CASE/root/var/lib/pacman/sync/plasma-fusion-full-candidates.db"
  SESSION='' VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" \
    EXTRA_ENV="FAKE_SUDO_FAIL_SYNC_RM=1" run "$sh" $AUR -- --full-restore --yes
  expect "Step 5 sync DB removal failure preserves full-restore.txt" \
    bash -c '[ "$1" = 1 ] && [ -s "$2" ]' "$OUT" "$RC" "$ARCHREC"
  rm -f "$CASE/root/var/lib/pacman/sync/plasma-fusion-full-candidates.db"

  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  rm -rf "$ARCH_GPG"
  SESSION='' VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" run "$sh" $AUR -- --full-restore --yes
  expect "Step 5 missing keyring directory stops exit 1 keeping full-restore.txt" \
    bash -c '[ "$1" = 1 ] && grep -qF "could not inspect repository keyring" <<<"$0" && [ -s "$2" ]' "$OUT" "$RC" "$ARCHREC"

  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" EXTRA_ENV="FAKE_GPG_MODE=err" \
    run "$sh" $AUR -- --full-restore --yes
  expect "Step 5 pre-delete gpg inspection error stops exit 1 keeping full-restore.txt" \
    bash -c '[ "$1" = 1 ] && grep -qF "could not inspect repository keyring" <<<"$0" && [ -s "$2" ]' "$OUT" "$RC" "$ARCHREC"

  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" EXTRA_ENV="FAKE_GPG_MODE=err_after_first FAKE_GPG_PRESENT_FP=$TEST_FP" \
    run "$sh" $AUR -- --full-restore --yes
  expect "Step 5 post-delete gpg inspection error stops exit 1 keeping full-restore.txt" \
    bash -c '[ "$1" = 1 ] && grep -qF "failed to delete or re-verify repository key" <<<"$0" && [ -s "$2" ]' "$OUT" "$RC" "$ARCHREC"

  # Stage 2: real gpg.conf invalid-option error returns exit 2 -> treated as inspection error (not absent), keeping full-restore.txt.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  printf 'invalid-option-xyz\n' >"$ARCH_GPG/gpg.conf"
  SESSION='' VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" run "$sh" $AUR -- --full-restore --yes
  expect "Step 5 real gpg.conf error stops exit 1 keeping full-restore.txt" \
    bash -c '[ "$1" = 1 ] && grep -qF "could not inspect repository keyring" <<<"$0" && [ -s "$2" ]' "$OUT" "$RC" "$ARCHREC"
  rm -f "$ARCH_GPG/gpg.conf"

  # Stage 2: pacman-conf failing DBPath or GPGDir stops Step 5 cleanup keeping full-restore.txt.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  cp "$ARCHCONF" "$CASE/archconf.before_pcfail"
  SESSION='' VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" EXTRA_ENV="FAKE_PACMAN_CONF_FAIL_KEY=DBPath" \
    run "$sh" $AUR -- --full-restore --yes
  expect "Step 5 stops exit 1 when pacman-conf fails DBPath" \
    bash -c '[ "$1" = 1 ] && [ -s "$2" ]' "$OUT" "$RC" "$ARCHREC"
  expect "  leaving pacman.conf untouched on DBPath failure" same_file "$ARCHCONF" "$CASE/archconf.before_pcfail"

  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  rm -rf "$ARCH_GPG" && mkdir -p "$ARCH_GPG" && chmod 700 "$ARCH_GPG"
  gpg --homedir "$ARCH_GPG" --batch --import "$BASE/test-key.asc" >/dev/null 2>&1
  SESSION='' VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" EXTRA_ENV="FAKE_PACMAN_CONF_FAIL_KEY=GPGDir" \
    run "$sh" $AUR -- --full-restore --yes
  expect "Step 5 stops exit 1 when pacman-conf fails GPGDir" \
    bash -c '[ "$1" = 1 ] && grep -qF "could not read GPGDir" <<<"$0" && [ -s "$2" ]' "$OUT" "$RC" "$ARCHREC"
  rm -f "$CASE/archconf.before_pcfail"

  # Stage 2: pgrep runtime failure and missing pgrep fail closed (exit 3, never treat as stopped).
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="WAYLAND_DISPLAY=wayland-0 FAKE_PGREP_RC=2" run "$sh" $AUR -- --full-restore --yes
  expect "pgrep runtime error with WAYLAND_DISPLAY refuses exit 3 before consent" \
    bash -c '[ "$1" = 3 ] && grep -qF "could not inspect running Plasma processes" <<<"$0"' "$OUT" "$RC"
  expect "  without calling sudo" no_change

  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_PGREP_RC=2 PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
    run "$sh" $AUR -- --full-restore --yes
  expect "pgrep runtime error during arch_stop_plasma refuses exit 3" \
    bash -c '[ "$1" = 3 ] && grep -qF "could not inspect running Plasma processes" <<<"$0"' "$OUT" "$RC"
  expect "  without invoking pf-arch-restore" bash -c '! grep -q "^pf-arch-restore " <<<"$0"' "$LOG"

  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="WAYLAND_DISPLAY=wayland-0" run "$sh" pacman pacman-conf pacman-key vercmp systemctl loginctl gpg sudo yay busctl id -- --full-restore --yes
  expect "missing pgrep with WAYLAND_DISPLAY refuses exit 3 before consent" \
    bash -c '[ "$1" = 3 ] && grep -qF "pgrep" <<<"$0"' "$OUT" "$RC"
  expect "  without calling sudo" no_change

  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
    run "$sh" pacman pacman-conf pacman-key vercmp systemctl loginctl gpg sudo yay busctl id -- --full-restore --yes
  expect "missing pgrep in TTY mode refuses exit 3 in arch_check_restore_prereqs" \
    bash -c '[ "$1" = 3 ] && grep -qF "pgrep is missing" <<<"$0"' "$OUT" "$RC"
  expect "  before build hook or pf-arch-restore" bash -c '! grep -qE "^(build-hook|pf-arch-restore) " <<<"$0"' "$LOG"

  # Stage 2: stuck display manager or getty@tty1.service after systemctl stop refuses exit 3 naming already-stopped units (without claiming "Nothing was changed.").
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_ACTIVE_DMS=sddm.service,plasmalogin.service FAKE_STUCK_UNITS=plasmalogin.service PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
    run "$sh" $AUR -- --full-restore --yes
  expect "stuck plasmalogin.service after systemctl stop refuses exit 3" \
    bash -c '[ "$1" = 3 ] && grep -qF "could not stop plasmalogin.service" <<<"$0"' "$OUT" "$RC"
  expect "  naming already-stopped sddm.service without claiming nothing changed" \
    bash -c 'grep -qF "units stopped by this run: sddm.service" <<<"$0" && ! grep -qF "Nothing was changed." <<<"$0"' "$OUT"
  expect "  without invoking pf-arch-restore" bash -c '! grep -q "^pf-arch-restore " <<<"$0"' "$LOG"

  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_ACTIVE_DMS=sddm.service FAKE_SYSTEMCTL_POST_ISACTIVE_RC=1 PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
    run "$sh" $AUR -- --full-restore --yes
  expect "denied/failing post-stop systemctl is-active (exit 1) refuses exit 3" \
    bash -c '[ "$1" = 3 ] && grep -qF "could not stop sddm.service" <<<"$0" && ! grep -q "^pf-arch-restore " <<<"$2"' "$OUT" "$RC" "$LOG"

  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_SYSTEMCTL_ISACTIVE_RC=1 PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
    run "$sh" $AUR -- --full-restore --yes
  expect "failing initial systemctl is-active (exit 1) refuses exit 3 before swap" \
    bash -c '[ "$1" = 3 ] && grep -qF "could not inspect sddm.service state" <<<"$0" && ! grep -q "^pf-arch-restore " <<<"$2"' "$OUT" "$RC" "$LOG"

  printf '1 1000 tester tty1\n' >"$CASE/lc-sessions"
  printf 'Type=wayland\nDesktop=KDE\nTTY=tty1\nClass=user\n' >"$CASE/lc-info"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_ACTIVE_DMS=sddm.service,getty@tty1.service FAKE_STUCK_UNITS=getty@tty1.service FAKE_LOGINCTL_SESSIONS_FILE=$CASE/lc-sessions FAKE_LOGINCTL_INFO_FILE=$CASE/lc-info PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
    run "$sh" $AUR -- --full-restore --yes
  expect "stuck getty@tty1.service after systemctl stop refuses exit 3" \
    bash -c '[ "$1" = 3 ] && grep -qF "could not stop getty@tty1.service" <<<"$0"' "$OUT" "$RC"
  expect "  naming already-stopped sddm.service without claiming nothing changed" \
    bash -c 'grep -qF "units stopped by this run: sddm.service" <<<"$0" && ! grep -qF "Nothing was changed." <<<"$0"' "$OUT"
  expect "  without invoking pf-arch-restore" bash -c '! grep -q "^pf-arch-restore " <<<"$0"' "$LOG"
  rm -f "$CASE/lc-sessions" "$CASE/lc-info"

  plant_arch_local_descs() {
    local ver=$1 xdata=${2:-}
    shift
    [ $# -eq 0 ] || shift
    local p
    for p in "$@"; do
      mkdir -p "$CASE/root/var/lib/pacman/local/$p-$ver"
      if [ -n "$xdata" ]; then
        printf '%%NAME%%\n%s\n\n%%VERSION%%\n%s\n\n%%XDATA%%\n%s\n' "$p" "$ver" "$xdata" \
          >"$CASE/root/var/lib/pacman/local/$p-$ver/desc"
      else
        printf '%%NAME%%\n%s\n\n%%VERSION%%\n%s\n' "$p" "$ver" \
          >"$CASE/root/var/lib/pacman/local/$p-$ver/desc"
      fi
    done
  }

  # Stage 2: duplicate/empty kwin= line in built-against/navigation rejected in both staged check and pending-record check.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="FAKE_NAV_CONTENT=kwin=6.9.0\nkwin=\n PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/fake-build-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
    run "$sh" $AUR -- --full-restore --yes
  expect "staged built-against/navigation with duplicate/empty kwin= exits 1 before pf-arch-restore" \
    bash -c '[ "$1" = 1 ] && grep -qF "missing, empty, or duplicate kwin=" <<<"$0"' "$OUT" "$RC"
  expect "  without invoking pf-arch-restore" bash -c '! grep -q "^pf-arch-restore " <<<"$0"' "$LOG"

  mkdir -p "$CASE/root/usr/share/plasma-fusion/built-against"
  printf 'kwin=6.9.0\nkwin=\n' >"$CASE/root/usr/share/plasma-fusion/built-against/navigation"
  ARCHSTOCK7_NAV="plasma-workspace=6.8.4 kwin=6.9.0 plasma-fusion=+0.9.1-1 plasma-fusion-decoration=+0.9.1-1 plasma-fusion-settings=+0.9.1-1 plasma-fusion-navigation=+0.9.1-1 plasma-fusion-quicklook=+0.9.1-1 plasma-fusion-copytext=+0.9.1-1 plasma-fusion-style=+0.9.1-1 plasma-fusion-launcherentry=+0.9.1-1"
  plant_arch_local_descs 0.9.1-1 "" plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry
  SESSION='' VERSIONS=$ARCHSTOCK7_NAV run "$sh" $AUR -- --full-restore --yes
  expect "pending record with duplicate/empty kwin= in built-against/navigation stops exit 1" \
    bash -c '[ "$1" = 1 ] && grep -qF "NOT in a clean stock state" <<<"$0" && grep -qF "missing, empty, or duplicate kwin=" <<<"$0" && [ -s "$2" ]' "$OUT" "$RC" "$ARCHREC"
  rm -f "$CASE/root/var/lib/pacman/local/plasma-fusion-0.9.1-1/desc"
  printf 'kwin=6.9.0\n' >"$CASE/root/usr/share/plasma-fusion/built-against/navigation"
  SESSION='' VERSIONS=$ARCHSTOCK7_NAV run "$sh" $AUR -- --full-restore --yes
  expect "pending record with unreadable/missing local desc stops exit 1 keeping full-restore.txt" \
    bash -c '[ "$1" = 1 ] && grep -qF "could not read installed package metadata" <<<"$0" && [ -s "$2" ]' "$OUT" "$RC" "$ARCHREC"
  rm -rf "$CASE/root/usr/share/plasma-fusion" "$CASE/root/var/lib/pacman/local"

  # Stage 2: full-Arch uninstall helper exit 3 and exit 4 messages distinguish libalpm swap from plymouth cleanup.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  for _urc in 3 4; do
    SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
      EXTRA_ENV="FAKE_HELPER_RC=$_urc PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper" \
      run "$sh" $AUR -- uninstall --package-only --yes
    expect "full-Arch uninstall helper exit $_urc maps to exit 3 with libalpm/boot-splash wording" \
      bash -c '[ "$1" = 3 ] && grep -qF "the libalpm swap changed no packages" <<<"$0" && grep -qF "earlier boot-splash cleanup may have removed installer-added packages" <<<"$0"' "$OUT" "$RC"
  done

  # Stage 2: pending cleanup retry branches enforce arch_in_graphical_session after --dry-run and before consent.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" EXTRA_ENV="WAYLAND_DISPLAY=wayland-0" \
    run "$sh" $AUR -- --full-restore --dry-run
  expect "pending restore cleanup --dry-run inside Plasma still exits 0" [ "$RC" = 0 ]
  VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" EXTRA_ENV="WAYLAND_DISPLAY=wayland-0" \
    run "$sh" $AUR -- --full-restore --yes
  expect "pending restore cleanup inside Plasma refuses exit 3 before consent/sudo" \
    bash -c '[ "$1" = 3 ] && grep -qF "TTY" <<<"$0"' "$OUT" "$RC"
  expect "  without calling sudo" no_change
  VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" EXTRA_ENV="WAYLAND_DISPLAY=wayland-0" \
    run "$sh" $AUR -- uninstall --dry-run
  expect "pending uninstall cleanup --dry-run inside Plasma still exits 0" [ "$RC" = 0 ]
  VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" EXTRA_ENV="WAYLAND_DISPLAY=wayland-0" \
    run "$sh" $AUR -- uninstall --yes
  expect "pending uninstall cleanup inside Plasma refuses exit 3 before consent/sudo" \
    bash -c '[ "$1" = 3 ] && grep -qF "TTY" <<<"$0"' "$OUT" "$RC"
  expect "  without calling sudo" no_change

  # Stage 2: full-Arch uninstall --package-only --yes + pending-record cleanup on uninstall --yes.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  rm -rf "$ARCH_GPG" && mkdir -p "$ARCH_GPG" && chmod 700 "$ARCH_GPG"
  gpg --homedir "$ARCH_GPG" --batch --import "$BASE/test-key.asc" >/dev/null 2>&1
  : >"$CASE/plasma-running-flag"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 \
    EXTRA_ENV="CASE_STOP_FLAG=$CASE/plasma-running-flag FAKE_GPGDIR=$ARCH_GPG PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/fake-restore-helper PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK=$CASE/plasma-toggle-check PLASMA_FUSION_DEV_ARCH_STOP_HOOK=$CASE/fake-stop-hook" \
    run "$sh" $AUR -- uninstall --package-only --yes
  expect "full-Arch uninstall --package-only --yes exits 0" [ "$RC" = 0 ]
  expect "  stopped Plasma before changes" has_log "stop-hook"
  expect "  invoked pf-arch-restore --mode uninstall" has_log "pf-arch-restore --mode uninstall"
  expect "  without calling plasma-fusion restore" bash -c '! grep -q "^plasma-fusion restore" <<<"$0"' "$LOG"
  expect "  cleaned section, key, and full-restore.txt" bash -c '! grep -q "^\[plasma-fusion-full\]" "$0" && ! gpg --homedir "$1" --batch --list-keys "$2" >/dev/null 2>&1 && [ ! -e "$3" ]' "$ARCHCONF" "$ARCH_GPG" "$ARCHREC"
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" \
    run "$sh" $AUR -- uninstall --yes
  expect "pending Arch record cleanup on uninstall --yes finishes and exits 0" [ "$RC" = 0 ]
  expect "  cleaning [plasma-fusion-full] and full-restore.txt" bash -c '! grep -q "^\[plasma-fusion-full\]" "$0" && [ ! -e "$1" ]' "$ARCHCONF" "$ARCHREC"

  # Stage 2: interrupted full-Arch uninstall (missing kwin, plasma-fusion present) never routes to stock pacman -Rns.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  plant_arch_local_descs 0.9.1-157 "set=157" plasma-fusion
  SESSION='' VERSIONS="plasma-workspace=6.8.4 plasma-fusion=+0.9.1-157" \
    run "$sh" $AUR -- uninstall --package-only --yes
  expect "interrupted full-Arch uninstall with readable record exits 1" [ "$RC" = 1 ]
  expect "  reporting non-stock state with install.sh uninstall hint" \
    bash -c 'grep -qF "NOT in a clean stock state" <<<"$0" && grep -qF "install.sh uninstall --package-only" <<<"$0"' "$OUT"
  expect "  never running pacman -Rns" bash -c '! grep -q -- "-Rns" <<<"$0"' "$LOG"
  expect "  keeping full-restore.txt and [plasma-fusion-full] intact" \
    bash -c '[ -s "$0" ] && grep -q "^\[plasma-fusion-full\]" "$1"' "$ARCHREC" "$ARCHCONF"

  if [ "$(id -u)" = 0 ]; then
    echo "SKIP $SHNAME: Arch 0700 interrupted uninstall checks (the tests run as root)"
  else
    RECDIR=$CASE/root/var/lib/plasma-fusion
    chmod 000 "$RECDIR"
    SESSION='' EXTRA_ENV="FAKE_ROOT_DIR=$RECDIR" VERSIONS="plasma-workspace=6.8.4 plasma-fusion=+0.9.1-157" \
      run "$sh" $AUR -- uninstall --package-only --yes
    expect "interrupted full-Arch uninstall under 0700 hidden record exits 1" [ "$RC" = 1 ]
    expect "  reporting non-stock state without running pacman -Rns" \
      bash -c 'grep -qF "NOT in a clean stock state" <<<"$0" && ! grep -q -- "-Rns" <<<"$1"' "$OUT" "$LOG"
    chmod 755 "$RECDIR"
    expect "  keeping hidden full-restore.txt intact" [ -s "$ARCHREC" ]

    rm -f "$ARCHREC"
    chmod 000 "$RECDIR"
    SESSION='' EXTRA_ENV="FAKE_ROOT_DIR=$RECDIR" VERSIONS="plasma-workspace=6.8.4 plasma-fusion=+0.9.1-157" \
      run "$sh" $AUR -- uninstall --package-only --yes
    expect "0700 dir without record and missing kwin exits 1 (not nothing-to-do)" [ "$RC" = 1 ]
    expect "  naming missing kwin without running pacman -Rns" \
      bash -c '! grep -qF "nothing to do" <<<"$0" && grep -qF "stock kwin is missing" <<<"$0" && ! grep -q -- "-Rns" <<<"$1"' "$OUT" "$LOG"
    VERSIONS="plasma-workspace=6.8.4 kwin=6.8.4 plasma-fusion=0.9.1" KWIN_RUNNING=6.8.4 \
      EXTRA_ENV=$S68 run "$sh" $AUR -- uninstall --dry-run
    expect "healthy stock Arch with 0700 dir and no record keeps stock uninstall --dry-run sudo-free" \
      bash -c '[ "$1" = 0 ] && ! grep -q "^sudo " <<<"$0"' "$LOG" "$RC"
    SESSION='' EXTRA_ENV="FAKE_ROOT_DIR=$RECDIR" \
      VERSIONS="plasma-workspace=6.9.0 kwin=6.9.0 plasma-fusion=0.9.1" \
      run "$sh" $AUR -- uninstall --package-only --yes
    expect "healthy stock Arch with 0700 dir and no record still enforces Plasma gate on real uninstall" \
      bash -c '[ "$1" = 3 ] && grep -qF "newer than Plasma Fusion" <<<"$0" && ! grep -q -- "-Rns" <<<"$2"' "$OUT" "$RC" "$LOG"
    chmod 755 "$RECDIR"
  fi

  # Stage 2: pending --full-restore cleanup record under uninstall (_hp_cnt=7) refuses exit 3.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  mkdir -p "$CASE/root/usr/share/plasma-fusion/built-against"
  printf 'kwin=6.9.0\n' >"$CASE/root/usr/share/plasma-fusion/built-against/navigation"
  plant_arch_local_descs 0.9.1-1 "" plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry
  ARCHSTOCK7="plasma-workspace=6.8.4 kwin=6.9.0 plasma-fusion=+0.9.1-1 plasma-fusion-decoration=+0.9.1-1 plasma-fusion-settings=+0.9.1-1 plasma-fusion-navigation=+0.9.1-1 plasma-fusion-quicklook=+0.9.1-1 plasma-fusion-copytext=+0.9.1-1 plasma-fusion-style=+0.9.1-1 plasma-fusion-launcherentry=+0.9.1-1"
  SESSION='' VERSIONS=$ARCHSTOCK7 run "$sh" $AUR -- uninstall --yes
  expect "pending --full-restore record under uninstall refuses exit 3" [ "$RC" = 3 ]
  expect "  instructing user to finish --full-restore first" has_out "install.sh --full-restore"
  expect "  without running pacman -Rns" bash -c '! grep -q -- "-Rns" <<<"$0"' "$LOG"
  expect "  keeping full-restore.txt and [plasma-fusion-full] intact" \
    bash -c '[ -s "$0" ] && grep -q "^\[plasma-fusion-full\]" "$1"' "$ARCHREC" "$ARCHCONF"
  if [ "$(id -u)" = 0 ]; then
    echo "SKIP $SHNAME: Arch 0700 hidden pending --full-restore uninstall check (the tests run as root)"
  else
    RECDIR=$CASE/root/var/lib/plasma-fusion
    chmod 000 "$RECDIR"
    SESSION='' EXTRA_ENV="FAKE_ROOT_DIR=$RECDIR" VERSIONS=$ARCHSTOCK7 \
      run "$sh" $AUR -- uninstall --package-only --yes
    expect "hidden 0700 pending --full-restore record under stock uninstall refuses exit 3" [ "$RC" = 3 ]
    expect "  instructing user to finish --full-restore first" has_out "install.sh --full-restore"
    expect "  without running pacman -Rns" bash -c '! grep -q -- "-Rns" <<<"$0"' "$LOG"
    chmod 755 "$RECDIR"
    expect "  keeping hidden full-restore.txt and [plasma-fusion-full] intact" \
      bash -c '[ -s "$0" ] && grep -q "^\[plasma-fusion-full\]" "$1"' "$ARCHREC" "$ARCHCONF"
  fi
  rm -rf "$CASE/root/usr/share/plasma-fusion" "$CASE/root/var/lib/pacman/local"

  # Stage 2: interrupted Step 5 retry for legacy 7-package restore (pre-launcherentry) succeeds,
  # while uninstall still refuses exit 3 and partial 7-of-8 sets missing another package fail.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  mkdir -p "$CASE/root/usr/share/plasma-fusion/built-against"
  printf 'kwin=6.9.0\n' >"$CASE/root/usr/share/plasma-fusion/built-against/navigation"
  plant_arch_local_descs 0.11.0-1 "" plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style
  ARCHSTOCK_LEGACY7="plasma-workspace=6.8.4 kwin=6.9.0 plasma-fusion=+0.11.0-1 plasma-fusion-decoration=+0.11.0-1 plasma-fusion-settings=+0.11.0-1 plasma-fusion-navigation=+0.11.0-1 plasma-fusion-quicklook=+0.11.0-1 plasma-fusion-copytext=+0.11.0-1 plasma-fusion-style=+0.11.0-1"
  SESSION='' VERSIONS=$ARCHSTOCK_LEGACY7 run "$sh" $AUR -- uninstall --yes
  expect "legacy 7-package pending --full-restore record under uninstall refuses exit 3" [ "$RC" = 3 ]
  expect "  instructing user to finish --full-restore first" has_out "install.sh --full-restore"
  expect "  without running pacman -Rns" bash -c '! grep -q -- "-Rns" <<<"$0"' "$LOG"
  expect "  keeping full-restore.txt and [plasma-fusion-full] intact" \
    bash -c '[ -s "$0" ] && grep -q "^\[plasma-fusion-full\]" "$1"' "$ARCHREC" "$ARCHCONF"

  rm -rf "$ARCH_GPG" && mkdir -p "$ARCH_GPG" && chmod 700 "$ARCH_GPG"
  gpg --homedir "$ARCH_GPG" --batch --import "$BASE/test-key.asc" >/dev/null 2>&1
  SESSION='' VERSIONS=$ARCHSTOCK_LEGACY7 EXTRA_ENV="FAKE_GPGDIR=$ARCH_GPG" \
    run "$sh" $AUR -- --full-restore --yes
  expect "interrupted Step 5 retry for legacy 7-package restore finishes and exits 0" [ "$RC" = 0 ]
  expect "  removing [plasma-fusion-full] from pacman.conf" bash -c '! grep -q "^\[plasma-fusion-full\]" "$0"' "$ARCHCONF"
  expect "  deleting recorded repository key from keyring" bash -c '! gpg --homedir "$0" --batch --list-keys "$1" >/dev/null 2>&1' "$ARCH_GPG" "$TEST_FP"
  expect "  deleting full-restore.txt and backup last" bash -c '[ ! -e "$0" ] && [ ! -e "$1" ]' "$ARCHREC" "$CASE/root/var/lib/plasma-fusion/pacman.conf.bak"

  # Partial 7-of-8 set missing a non-legacy package (plasma-fusion-style) must still fail exit 1.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  plant_arch_local_descs 0.11.0-1 "" plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-launcherentry
  ARCHSTOCK_BAD7="plasma-workspace=6.8.4 kwin=6.9.0 plasma-fusion=+0.11.0-1 plasma-fusion-decoration=+0.11.0-1 plasma-fusion-settings=+0.11.0-1 plasma-fusion-navigation=+0.11.0-1 plasma-fusion-quicklook=+0.11.0-1 plasma-fusion-copytext=+0.11.0-1 plasma-fusion-launcherentry=+0.11.0-1"
  SESSION='' VERSIONS=$ARCHSTOCK_BAD7 run "$sh" $AUR -- --full-restore --yes
  expect "partial 7-of-8 pending record missing plasma-fusion-style still stops exit 1" \
    bash -c '[ "$1" = 1 ] && grep -qF "NOT in a clean stock state" <<<"$0" && [ -s "$2" ] && grep -q "^\[plasma-fusion-full\]" "$3"' "$OUT" "$RC" "$ARCHREC" "$ARCHCONF"

  # Legacy 7-package set where one package is still a full build (pkgrel > 99) must still fail exit 1.
  plant_arch_local_descs 0.11.0-101 "set=101" plasma-fusion-style
  ARCHSTOCK_LEGACY7_FULL="plasma-workspace=6.8.4 kwin=6.9.0 plasma-fusion=+0.11.0-1 plasma-fusion-decoration=+0.11.0-1 plasma-fusion-settings=+0.11.0-1 plasma-fusion-navigation=+0.11.0-1 plasma-fusion-quicklook=+0.11.0-1 plasma-fusion-copytext=+0.11.0-1 plasma-fusion-style=+0.11.0-101"
  SESSION='' VERSIONS=$ARCHSTOCK_LEGACY7_FULL run "$sh" $AUR -- --full-restore --yes
  expect "legacy 7-package pending record with a full build still stops exit 1" \
    bash -c '[ "$1" = 1 ] && grep -qF "is still a full build" <<<"$0" && [ -s "$2" ] && grep -q "^\[plasma-fusion-full\]" "$3"' "$OUT" "$RC" "$ARCHREC" "$ARCHCONF"
  rm -rf "$CASE/root/usr/share/plasma-fusion" "$CASE/root/var/lib/pacman/local"

  # Stage 2: interrupted Step 5 retry keeps recorded section_name when already removed even if another full section exists.
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full-candidates "$TEST_FP"
  cp "$ARCHCONF" "$CASE/archconf.before_retry"
  mkdir -p "$CASE/root/var/lib/pacman/sync"
  : >"$CASE/root/var/lib/pacman/sync/plasma-fusion-full-candidates.db"
  rm -rf "$ARCH_GPG" && mkdir -p "$ARCH_GPG" && chmod 700 "$ARCH_GPG"
  gpg --homedir "$ARCH_GPG" --batch --import "$BASE/test-key.asc" >/dev/null 2>&1
  SESSION='' VERSIONS="plasma-workspace=6.8.4 kwin=6.9.0" EXTRA_ENV="FAKE_GPGDIR=$ARCH_GPG" \
    run "$sh" $AUR -- --full-restore --yes
  expect "interrupted Step 5 retry with already-removed section_name finishes and exits 0" [ "$RC" = 0 ]
  expect "  without deleting another configured [plasma-fusion-full] section" same_file "$ARCHCONF" "$CASE/archconf.before_retry"
  expect "  removing stale sync db for recorded section_name" [ ! -e "$CASE/root/var/lib/pacman/sync/plasma-fusion-full-candidates.db" ]
  expect "  deleting recorded repository key from keyring" bash -c '! gpg --homedir "$0" --batch --list-keys "$1" >/dev/null 2>&1' "$ARCH_GPG" "$TEST_FP"
  expect "  deleting full-restore.txt and backup last" bash -c '[ ! -e "$0" ] && [ ! -e "$1" ]' "$ARCHREC" "$CASE/root/var/lib/plasma-fusion/pacman.conf.bak"

  # Stage 2: stamped installer ignores all five PLASMA_FUSION_DEV_ARCH_* overrides.
  cat >"$CASE/evil-arch-hook" <<'EOF'
#!/bin/sh
printf 'evil-arch-hook\n'
touch "$EVIL_MARK"
exit 0
EOF
  chmod +x "$CASE/evil-arch-hook"
  rm -f "$CASE/evil-arch-ran"
  ALL_TOOLS="rpm sudo dnf pacman pacman-conf pacman-key vercmp pgrep systemctl loginctl gpg dpkg-query dpkg-deb dpkg apt-get add-apt-repository yay busctl id"
  ARCH_HOOK_ENV="EVIL_MARK=$CASE/evil-arch-ran PLASMA_FUSION_DEV_ARCH_BUILD_HOOK=$CASE/evil-arch-hook PLASMA_FUSION_DEV_ARCH_RESTORE_HELPER=$CASE/evil-arch-hook PLASMA_FUSION_DEV_ARCH_RESTORE_SRC=$CASE/evil-arch-hook PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK=$CASE/evil-arch-hook PLASMA_FUSION_DEV_ARCH_STOP_HOOK=$CASE/evil-arch-hook DEV_ARCH_BUILD_HOOK=$CASE/evil-arch-hook DEV_ARCH_PLASMA_CHECK=$CASE/evil-arch-hook"
  DEV='' SCRIPT=$STAMPED_ARCH EXTRA_ENV="$ARCH_HOOK_ENV" run "$sh" $ALL_TOOLS -- --full-restore --dry-run
  expect "stamped installer ignores PLASMA_FUSION_DEV_ARCH_* on --full-restore --dry-run" bash -c '[ ! -e "$0" ] && ! grep -qE "evil-arch-hook|test mode" <<<"$1$2"' "$CASE/evil-arch-ran" "$OUT" "$LOG"
  DEV='' SCRIPT=$STAMPED_ARCH EXTRA_ENV="$ARCH_HOOK_ENV" run "$sh" $ALL_TOOLS -- uninstall --dry-run
  expect "stamped installer ignores PLASMA_FUSION_DEV_ARCH_* on uninstall --dry-run" bash -c '[ ! -e "$0" ] && ! grep -qE "evil-arch-hook|test mode" <<<"$1$2"' "$CASE/evil-arch-ran" "$OUT" "$LOG"
  if [ -r /etc/os-release ] && grep -qE '^ID="?arch"?' /etc/os-release; then
    DEV='' SESSION='' SCRIPT=$STAMPED_ARCH PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL \
      EXTRA_ENV="$ARCH_HOOK_ENV FAKE_PLASMA_PROCS=1 WAYLAND_DISPLAY=wayland-0" \
      run "$sh" $AUR -- --full-restore --yes
    expect "stamped Arch installer ignores PLASMA_FUSION_DEV_ARCH_PLASMA_CHECK in full-Arch path" bash -c '[ "$1" = 3 ] && [ ! -e "$0" ]' "$CASE/evil-arch-ran" "$RC"
    expect "  calling pgrep rather than the dev check hook" has_log "pgrep -x kwin_wayland"
  fi
  rm -rf "$CASE/root/var/lib/plasma-fusion" "$CASE/root/etc/pacman.conf" "$CASE/root/var/lib/pacman" "$ARCH_GPG"
  rm -f "$CASE/evil-arch-ran" "$CASE/archconf.snap" "$CASE/archrec.snap" "$CASE/archconf.before_bad" "$CASE/archconf.before_oldpv" "$CASE/archconf.before_retry" "$CASE/plasma-running-flag"

  VERSIONS="plasma-workspace=6.8.4 kwin=6.8.4" KWIN_RUNNING=6.8.4 EXTRA_ENV=$S68 run "$sh" $AUR -- uninstall --yes --package-only
  expect "uninstall on stock Arch with no plasma-fusion is still nothing to do" [ "$RC" = 0 ]
  expect "  changing nothing" no_change
  # full_arch_status_full
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 EXTRA_ENV=$S68 run "$sh" $AUR -- status
  expect "status on a full Arch machine says the full profile" has_out "profile: full"
  expect "  naming the fork's KWin package" has_out "kwin-fusion 6.8.4.pf1-157"
  VERSIONS="plasma-workspace=6.8.4 kwin=6.8.4 plasma-fusion=0.9.1" KWIN_RUNNING=6.8.4 EXTRA_ENV=$S68 run "$sh" $AUR -- status
  expect "status on a stock Arch machine says the stock profile" has_out "profile: stock"
  # full_arch_session_fork_kwin: the running KWin says 6.8.4 for kwin-fusion 6.8.4.pf1-157
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 EXTRA_ENV=$S68 run "$sh" $AUR -- update --dry-run
  expect "update on a full Arch machine reads the fork's KWin as the one that runs" [ "$RC" = 0 ]
  expect "  (no log-out advice)" hasnt_out "Plasma was updated since you logged in"
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.3 EXTRA_ENV=$S68 run "$sh" $AUR -- update --dry-run
  expect "an older running KWin is still refused" [ "$RC" = 3 ]
  expect "  naming the two versions" has_out "KWin 6.8.3 runs, 6.8.4 is installed"
  # Only a full set's pkgrel is read that way (as tools/plasma-fusion's profile_lines does).
  PROVIDES=kwin=kwin-fusion VERSIONS="plasma-workspace=6.8.4 plasma-fusion=0.9.1 plasma-fusion-full=0.9.1 kwin-fusion=+6.8.4.pf1-3" \
    KWIN_RUNNING=6.8.4 EXTRA_ENV=$S68 run "$sh" $AUR -- update --dry-run
  expect "a fork pkgrel below a full set's is not stripped" [ "$RC" = 3 ]
  PROVIDES=kwin=kwin-custom VERSIONS="plasma-workspace=6.8.4 plasma-fusion=0.9.1 plasma-fusion-full=0.9.1 kwin-custom=+6.8.4.pf1-157" \
    KWIN_RUNNING=6.8.4 EXTRA_ENV=$S68 run "$sh" $AUR -- update --dry-run
  expect "another provider with a .pf version is not read as kwin-fusion" [ "$RC" = 3 ]
  # full_arch_already_full: --full on a full Arch machine says so and runs nothing
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 \
    EXTRA_ENV="$S68 PLASMA_FUSION_DEV_FULL_ARCH=1" run "$sh" $AUR -- --full --yes
  expect "--full on a full Arch machine is nothing to do" [ "$RC" = 0 ]
  expect "  naming the fork's KWin package" has_out "the full profile is already installed (kwin-fusion 6.8.4.pf1-157)"
  expect "  offering no Fedora restore" hasnt_out "--full-restore"
  expect "  changing nothing" no_change
  # full_arch_fork_without_meta: kwin-fusion without plasma-fusion-full is refused, naming
  # pacman's way back to the metapackage
  PROVIDES=kwin=kwin-fusion VERSIONS="plasma-workspace=6.8.4 plasma-fusion=0.9.1 kwin-fusion=+6.8.4.pf1-157" \
    KWIN_RUNNING=6.8.4 EXTRA_ENV="$S68 PLASMA_FUSION_DEV_FULL_ARCH=1" run "$sh" $AUR -- --full --yes
  expect "--full with kwin-fusion but no metapackage is refused" [ "$RC" = 3 ]
  expect "  naming pacman's way" has_out "sudo pacman -Syu plasma-fusion-full"
  expect "  not dnf's" hasnt_out "dnf"
  expect "  changing nothing" no_change
  # full_arch_update: update on a full Arch machine is the system's own pacman -Syu, which moves
  # the set through its repository and keeps pacman's questions (no --noconfirm, no AUR helper).
  ARCH_WARNING='If pacman -Syu asks "Remove plasma-fusion-full? [y/N]", answer no and wait for a matching set.'
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 EXTRA_ENV=$S68 run "$sh" $AUR -- update --dry-run
  expect "update on a full Arch machine plans pacman -Syu" has_out "  sudo pacman -Syu   ("
  expect "  saying what not to answer" has_out "  note: $ARCH_WARNING"
  expect "  and no AUR build" hasnt_out "yay -S"
  expect "  changing nothing in a dry run" no_change
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 EXTRA_ENV=$S68 run "$sh" $AUR -- update --yes
  expect "update on a full Arch machine runs pacman -Syu" bash -c 'grep -qx "sudo pacman -Syu" <<<"$0"' "$LOG"
  expect "  keeping pacman's questions (no --noconfirm)" bash -c '! grep -q -- "--noconfirm" <<<"$0"' "$LOG"
  expect "  without yay" bash -c '! grep -q "^yay" <<<"$0"' "$LOG"
  expect "  then says what not to answer" has_out "$ARCH_WARNING"
  expect "  and runs the per-user update" has_log "plasma-fusion update"
  expect "  exit 0" [ "$RC" = 0 ]
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 EXTRA_ENV=$S68 run "$sh" pacman sudo busctl id -- update --yes
  expect "update on a full Arch machine needs no AUR helper" has_log "sudo pacman -Syu"
  expect "  (no makepkg steps)" hasnt_out "makepkg -si"
  # kwin-fusion without the metapackage is a full machine too (as for uninstall and status): an
  # AUR helper there would install parts of the repository's set without the system update.
  PROVIDES=kwin=kwin-fusion VERSIONS="plasma-workspace=6.8.4 plasma-fusion=0.9.1 kwin-fusion=+6.8.4.pf1-157" \
    KWIN_RUNNING=6.8.4 EXTRA_ENV=$S68 run "$sh" $AUR -- update --yes
  expect "update with kwin-fusion but no metapackage runs pacman -Syu" bash -c 'grep -qx "sudo pacman -Syu" <<<"$0"' "$LOG"
  expect "  without yay" bash -c '! grep -q "^yay" <<<"$0"' "$LOG"
  PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL KWIN_RUNNING=6.8.4 EXTRA_ENV="$S68 FAKE_PACMAN_RC=1" run "$sh" $AUR -- update --yes
  expect "a pacman -Syu that stops is an error" [ "$RC" = 1 ]
  expect "  still saying what not to answer" has_out "$ARCH_WARNING"
  expect "  and running no per-user update" bash -c '! grep -q "^plasma-fusion update" <<<"$0"' "$LOG"
  VERSIONS="plasma-workspace=6.8.4 kwin=6.8.4 plasma-fusion=0.9.1" KWIN_RUNNING=6.8.4 EXTRA_ENV=$S68 run "$sh" $AUR -- update --yes
  expect "update on a stock Arch machine still builds with yay" has_log "yay -S --needed --noconfirm plasma-fusion"
  expect "  and runs no pacman -Syu" bash -c '! grep -q "pacman -Syu" <<<"$0"' "$LOG"
  expect "  nor says the full profile's warning" hasnt_out "$ARCH_WARNING"
  # Ubuntu
  osr ubuntu debian 26.10 stonking "Ubuntu 26.10"
  run "$sh" $DEB -- --yes
  expect "Kubuntu 26.10 adds the PPA" has_log "add-apt-repository -y ppa:archledger/plasma-fusion"
  expect "  and offers the boot splash step there too" has_out "plymouth-install.sh --select"
  expect "  and installs the eight packages" has_log "apt-get install -y plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry"
  expect "  waiting for dpkg's lock as apt does" has_log "plasma-fusion-launcherentry -o DPkg::Lock::Timeout=600"
  # an update holding apt's lists (no wait for that lock): tried again, 15 s apart
  APT_UPDATE_FAILS=2 run "$sh" $DEB sleep -- --yes
  expect "a failed apt-get update is tried again" bash -c '[ "$(grep -c "^apt-get update" <<<"$0")" = 3 ] && [ "$(grep -c "^sleep 15" <<<"$0")" = 2 ]' "$LOG"
  expect "  then installs" has_log "apt-get install -y plasma-fusion plasma-fusion-decoration"
  APT_UPDATE_FAILS=3 run "$sh" $DEB sleep -- --yes
  expect "three failed updates stop it" bash -c '[ "$1" = 1 ] && grep -q "apt-get update failed." <<<"$0"' "$OUT" "$RC"
  expect "  nothing installed" bash -c '! grep -q "^apt-get install" <<<"$0"' "$LOG"
  VERSIONS="$P675 plasma-fusion=0.2.0 plasma-fusion-decoration=0.2.0" run "$sh" $DEB -- uninstall --yes --package-only
  expect "a PPA uninstall removes the installed packages, waiting for dpkg's lock" has_log "apt-get remove -y plasma-fusion plasma-fusion-decoration -o DPkg::Lock::Timeout=600"
  # an update from a release before Quick Look, copy text and widget style (apt's --only-upgrade would skip them)
  VERSIONS="$P675 $P4" run "$sh" $DEB -- update --yes
  expect "a PPA update upgrades the four installed" has_log "apt-get install -y --only-upgrade plasma-fusion plasma-fusion-decoration plasma-fusion-settings plasma-fusion-navigation"
  expect "  and installs the new ones" has_log "apt-get install -y plasma-fusion-quicklook plasma-fusion-copytext plasma-fusion-style plasma-fusion-launcherentry"
  expect "  both waiting for dpkg's lock" bash -c '[ "$(grep -c "^apt-get install -y .* -o DPkg::Lock::Timeout=600$" <<<"$0")" = 2 ]' "$LOG"
  APT_SIM='Inst plasma-workspace [4:6.7.5-0ubuntu1] (4:6.8.0-0ubuntu1 Ubuntu:26.10 [amd64])\n' run "$sh" $DEB -- --yes
  expect "a PPA install that would upgrade part of Plasma is refused" [ "$RC" = 3 ]
  expect "  the PPA stays, nothing installed" bash -c 'grep -q "The PPA stays added; nothing was installed" <<<"$0" && ! grep -q "^apt-get install -y plasma-fusion" <<<"$1"' "$OUT" "$LOG"
  APT_SIM='Inst kwin-wayland [4:6.7.5-0ubuntu1] (4:6.8.0-0ubuntu1 Ubuntu:26.10 [amd64])\n' VERSIONS="$P675 $P4" run "$sh" $DEB -- update --yes
  expect "a PPA update that would upgrade part of Plasma is refused" [ "$RC" = 3 ]
  expect "  nothing upgraded" bash -c '! grep -q "^apt-get install -y --only-upgrade" <<<"$0"' "$LOG"
  osr ubuntu debian 26.04 resolute "Ubuntu 26.04 LTS"
  VERSIONS="plasma-workspace=6.6.6 kwin=6.6.6" KWIN_RUNNING=6.6.6 run "$sh" $DEB -- --dry-run
  expect "Kubuntu 26.04 (Plasma 6.6) is refused" [ "$RC" = 3 ]
  osr linuxmint "ubuntu debian" 22 wilma "Linux Mint 22"
  VERSIONS='' run "$sh" $DEB -- --dry-run
  expect "Mint without Plasma is refused" [ "$RC" = 3 ]
  # KDE neon and Debian testing: the release's .deb sets
  osr neon "ubuntu debian" 24.04 noble "KDE neon User Edition"
  RELEASE=$BASE/rel-good run "$sh" $DEB -- --yes
  expect "neon installs the neon .deb set" has_log "plasma-fusion-navigation_${V}-1~neon1_amd64.deb"
  expect "  all eight in one apt call" bash -c 'grep -c "^apt-get install -y .*plasma-fusion_.*~neon1_all.deb.*decoration.*settings.*navigation.*quicklook.*copytext.*style.*launcherentry" <<<"$0" | grep -q 1' "$LOG"
  expect "  waiting for dpkg's lock" bash -c 'grep -q "^apt-get install -y .*launcherentry.* -o DPkg::Lock::Timeout=600$" <<<"$0"' "$LOG"
  expect "  says the signature verified" has_out "signature verified"
  # a neon still at Plasma 6.7.5 while the release was built for 6.8.0: apt would upgrade KWin and
  # libplasma with it and keep plasmashell 6.7.5 (2026-10-18)
  BEHIND_SIM='Inst kwin-wayland [4:6.7.5-0zneon1] (4:6.8.0-0zneon1 KDE neon:noble [amd64])\nInst libplasma6 [6.7.5-0zneon1] (6.8.0-0zneon1 KDE neon:noble [amd64])\nInst plasma-fusion (0.2.0-1~neon1 local-deb [all])\n'
  APT_SIM=$BEHIND_SIM RELEASE=$BASE/rel-good run "$sh" $DEB -- --yes
  expect "neon behind the release's Plasma is refused" [ "$RC" = 3 ]
  expect "  naming what apt would upgrade" has_out "would also upgrade part of Plasma (kwin-wayland 4:6.7.5-0zneon1 -> 4:6.8.0-0zneon1, libplasma6 6.7.5-0zneon1 -> 6.8.0-0zneon1)"
  expect "  saying how to update first" has_out "KDE neon: sudo pkcon update"
  expect "  nothing installed" bash -c '! grep -q "^apt-get install" <<<"$0"' "$LOG"
  APT_SIM=$BEHIND_SIM RELEASE=$BASE/rel-good run "$sh" $DEB -- --dry-run
  expect "  and so is its dry run (the .debs checked before the plan)" [ "$RC" = 3 ]
  expect "  which names it too" has_out "would also upgrade part of Plasma (kwin-wayland"
  APT_SIM_RC=100 APT_SIM_ERR='E: Unable to correct problems, you have held broken packages.' RELEASE=$BASE/rel-good run "$sh" $DEB -- --yes
  expect "a failed apt dry run stops it" [ "$RC" = 1 ]
  expect "  with apt's words" has_out "apt's dry run of the install failed, so nothing was installed: E: Unable to correct problems"
  expect "  nothing installed" bash -c '! grep -q "^apt-get install" <<<"$0"' "$LOG"
  APT_SIM='Inst plasma-fusion (0.2.0-1~neon1 local-deb [all])\nInst tesseract-ocr (5.3.4-1 Ubuntu:24.04 [amd64])\nInst libc6 [2.39-0ubuntu8] (2.39-0ubuntu9 Ubuntu:24.04 [amd64])\n' \
    RELEASE=$BASE/rel-good run "$sh" $DEB -- --yes
  expect "an install that upgrades nothing of Plasma goes on" has_log "apt-get install -y"
  osr debian "" "" forky "Debian GNU/Linux forky/sid"
  RELEASE=$BASE/rel-good run "$sh" $DEB -- --yes
  expect "Debian testing installs the testing set" has_log "plasma-fusion-settings_${V}-1~testing1_amd64.deb"
  # GitHub renames the files ('~' -> '.'); the installer finds them and checks them by their names.
  RELEASE=$BASE/rel-github run "$sh" $DEB -- --yes
  expect "Debian testing installs from GitHub's renamed files" [ "$RC" = 0 ]
  expect "  the whole testing set" has_log "plasma-fusion-navigation_${V}-1~testing1_amd64.deb"
  osr neon "ubuntu debian" 24.04 noble "KDE neon User Edition"
  RELEASE=$BASE/rel-github run "$sh" $DEB -- --yes
  expect "neon installs from GitHub's renamed files" has_log "plasma-fusion-decoration_${V}-1~neon1_amd64.deb"
  osr debian "" "" forky "Debian GNU/Linux forky/sid"
  osr pika "ubuntu debian" 26.10 stonking "Another derivative"
  RELEASE=$BASE/rel-good run "$sh" $DEB -- --yes
  expect "another derivative gets the shared part only" has_log "plasma-fusion_${V}-1_all.deb"
  expect "  and is told what is left out" has_out "no build of the compiled parts (the window decoration, settings page, tablet gestures, Quick Look, copy text's selection and widget style)"
  osr debian "" 13 trixie "Debian GNU/Linux 13"
  VERSIONS="plasma-workspace=6.3.6 kwin=6.3.6" RELEASE=$BASE/rel-good run "$sh" $DEB -- --dry-run
  expect "Debian 13 (Plasma 6.3) is refused" [ "$RC" = 3 ]
  # integrity
  osr neon "ubuntu debian" 24.04 noble "KDE neon User Edition"
  RELEASE=$BASE/rel-unsigned run "$sh" $DEB -- --yes
  expect "a missing signature stops it" [ "$RC" = 1 ]
  expect "  saying so" has_out "SHA256SUMS.asc is missing"
  expect "  nothing installed" bash -c '! grep -q "^apt-get install" <<<"$0"' "$LOG"
  RELEASE=$BASE/rel-otherkey run "$sh" $DEB -- --yes
  expect "a signature by another key stops it" [ "$RC" = 1 ]
  expect "  nothing installed" bash -c '! grep -q "^apt-get install" <<<"$0"' "$LOG"
  RELEASE=$BASE/rel-sumsedit run "$sh" $DEB -- --yes
  expect "an edited SHA256SUMS fails its signature" [ "$RC" = 1 ]
  RELEASE=$BASE/rel-tampered run "$sh" $DEB -- --yes
  expect "a tampered package fails its checksum" [ "$RC" = 1 ]
  expect "  saying so" has_out "checksum mismatch"
  expect "  nothing installed" bash -c '! grep -q "^apt-get install" <<<"$0"' "$LOG"
  KEYFILE=$BASE/sub-key.asc KEYFP=$SUB_PRIMARY RELEASE=$BASE/rel-subkey run "$sh" $DEB -- --yes
  expect "a signature by a subkey of the pinned key is accepted" has_log "apt-get install -y"
  KEYFILE=$BASE/sub-key.asc KEYFP=$SUB_PRIMARY RELEASE=$BASE/rel-good run "$sh" $DEB -- --yes
  expect "  and the pinned key's fingerprint is what counts" [ "$RC" = 1 ]
  RELEASE=$BASE/rel-unsigned run "$sh" $DEB -- --yes --insecure-no-sig
  expect "--insecure-no-sig installs on checksums alone" has_log "apt-get install -y"
  VERSIONS="$P675 plasma-fusion=0.3.0" RELEASE=$BASE/rel-good run "$sh" $DEB -- update --yes
  expect "no downgrade from 0.3.0 to 0.2.0" [ "$RC" = 3 ]
  expect "  nothing installed" bash -c '! grep -q "^apt-get install" <<<"$0"' "$LOG"
  # NixOS
  osr nixos "" 26.11 "" "NixOS 26.11"
  run "$sh" nix-store id -- --dry-run
  expect "NixOS prints the flake lines" has_out "plasma-fusion.nixosModules.default"
  expect "  pinned to the release tag" has_out "github:archledger/plasma-fusion/v$V"
  expect "  exits 0 without sudo" [ "$RC" = 0 ]
  VERSIONS="plasma-workspace=6.6.6 kwin=6.6.6" run "$sh" nix-store id -- --dry-run
  expect "NixOS 26.05 (Plasma 6.6) is refused" [ "$RC" = 3 ]
  # truncated downloads run nothing
  osr fedora "" 44 "" "Fedora Linux 44"
  size=$(stat -c %s "$INSTALLER")
  ran=0
  for cut in 200 1000 4000 9000 $((size / 2)) $((size - 40)) $((size - 12)); do
    head -c "$cut" "$INSTALLER" >"$CASE/truncated.sh"
    SCRIPT=$CASE/truncated.sh run "$sh" $FED -- --yes
    [ -z "$LOG" ] || ran=1
    if [ "$cut" -ge "$((size / 2))" ] && has_out "Plasma Fusion $V installer"; then ran=1; fi
  done
  expect "a truncated download runs nothing" [ "$ran" = 0 ]

  # PATH isolation (#321): unlisted host AUR helpers, package managers, privilege/system mutators,
  # compilers, and plasma-fusion must never resolve or execute from the fallback PATH.
  HOST_MUTATORS=(
    yay paru makepkg pacman pacman-conf pacman-key vercmp dnf dnf5 rpm rpm-ostree
    apt-get apt-cache add-apt-repository dpkg dpkg-query dpkg-deb sudo pkexec
    systemctl loginctl busctl flatpak nix-store nix-env nixos-rebuild
    plasma-fusion pgrep ps cc gcc chroot systemd-nspawn unshare mount umount getent
  )
  POISON_BIN=$CASE/poison-host-bin
  POISON_PARU_BIN=$CASE/poison-paru-bin
  NOCURL_BIN=$CASE/no-curl-bin
  CWD_TRAP=$CASE/cwd-trap
  POISON_LOG=$CASE/poison.log
  rm -rf "$POISON_BIN" "$POISON_PARU_BIN" "$NOCURL_BIN" "$CWD_TRAP" "$POISON_LOG" "$CASE/probe-omitted.sh"
  mkdir -p "$POISON_BIN" "$POISON_PARU_BIN" "$NOCURL_BIN" "$CWD_TRAP"
  for _sb in "$SAFE_BIN"/*; do
    [ -e "$_sb" ] || continue
    _bn=${_sb##*/}
    ln -s -- "$_sb" "$POISON_BIN/$_bn"
    ln -s -- "$_sb" "$POISON_PARU_BIN/$_bn"
    [ "$_bn" = curl ] || ln -s -- "$_sb" "$NOCURL_BIN/$_bn"
  done
  for _m in "${HOST_MUTATORS[@]}"; do
    printf '#!/bin/sh\nprintf "%%s %%s\\n" %s "$*" >>"%s"\nexit 99\n' "$_m" "$POISON_LOG" >"$POISON_BIN/$_m"
    chmod +x "$POISON_BIN/$_m"
  done
  cp "$POISON_BIN/paru" "$POISON_PARU_BIN/paru"
  cp "$POISON_BIN/yay" "$NOCURL_BIN/yay"

  : >"$POISON_LOG"
  osr endeavouros arch "" "" "EndeavourOS"
  FAKE_PATH_TAIL="$POISON_BIN" run "$sh" pacman sudo busctl id -- --yes
  expect "PATH isolation: Arch derivative without helper ignores host yay/paru" has_out "makepkg -si"
  expect "  exiting 3 without invoking any host sentinel" bash -c '[ "$1" = 3 ] && [ ! -s "$0" ]' "$POISON_LOG" "$RC"

  : >"$POISON_LOG"
  osr arch "" "" "" "Arch Linux"
  FAKE_PATH_TAIL="$POISON_PARU_BIN" run "$sh" pacman sudo busctl id -- --yes
  expect "PATH isolation: Arch without helper ignores host paru" has_out "makepkg -si"
  expect "  exiting 3 without invoking host paru" bash -c '[ "$1" = 3 ] && [ ! -s "$0" ]' "$POISON_LOG" "$RC"

  : >"$POISON_LOG"
  osr fedora "" 44 "" "Fedora Linux 44"
  FAKE_PATH_TAIL="$POISON_BIN" run "$sh" $FED -- status
  expect "PATH isolation: status without plasma-fusion does not invoke host plasma-fusion" \
    bash -c '[ "$1" = 0 ] && grep -qF "profile: stock" <<<"$2" && [ ! -s "$0" ]' "$POISON_LOG" "$RC" "$OUT"

  : >"$POISON_LOG"
  osr ubuntu debian 26.10 stonking "Ubuntu 26.10"
  VERSIONS="$P675 plasma-fusion=0.2.0" FAKE_PATH_TAIL="$POISON_BIN" run "$sh" $DEB -- uninstall --yes --package-only
  expect "PATH isolation: Debian-family uninstall does not invoke host rpm or getent" \
    bash -c '[ "$1" = 0 ] && [ ! -s "$0" ]' "$POISON_LOG" "$RC"

  : >"$POISON_LOG"
  osr arch "" "" "" "Arch Linux"
  plant_arch_conf plasma-fusion-full
  plant_arch_rec plasma-fusion-full "$TEST_FP"
  SESSION='' PROVIDES=kwin=kwin-fusion VERSIONS=$ARCHFULL2 FAKE_PATH_TAIL="$POISON_BIN" \
    EXTRA_ENV="WAYLAND_DISPLAY=wayland-0" \
    run "$sh" pacman pacman-conf pacman-key vercmp systemctl loginctl gpg sudo yay busctl id -- --full-restore --yes
  expect "PATH isolation: missing pgrep refuses even when fallback PATH carries pgrep" \
    bash -c '[ "$1" = 3 ] && grep -qF "pgrep" <<<"$2" && [ ! -s "$0" ]' "$POISON_LOG" "$RC" "$OUT"

  cat >"$CASE/probe-omitted.sh" <<EOF
#!/bin/sh
leaked=0
for cmd in ${HOST_MUTATORS[*]}; do
  if p=\$(command -v "\$cmd" 2>/dev/null); then
    printf 'LEAKED %s=%s\n' "\$cmd" "\$p"
    leaked=1
  fi
done
exit "\$leaked"
EOF
  chmod +x "$CASE/probe-omitted.sh"
  SCRIPT="$CASE/probe-omitted.sh" FAKE_PATH_TAIL="$POISON_BIN" run "$sh" id --
  expect "PATH isolation: no unlisted mutator in FAKE_PATH_TAIL resolves via command -v" [ "$RC" = 0 ]
  SCRIPT="$CASE/probe-omitted.sh" run "$sh" id --
  expect "PATH isolation: default host PATH leaks no unlisted mutator via command -v" [ "$RC" = 0 ]

  : >"$POISON_LOG"
  osr fedora "" 44 "" "Fedora Linux 44"
  FAKE_PATH_TAIL="$NOCURL_BIN" run "$sh" $FED -- --dry-run
  expect "PATH isolation: FAKE_PATH_TAIL still narrows allowlisted utilities (e.g. omitting curl)" \
    bash -c '[ "$1" = 1 ] && grep -qF "needs curl" <<<"$2" && [ ! -s "$0" ]' "$POISON_LOG" "$RC" "$OUT"

  # Empty PATH segments (trailing/leading/double ':') must never resolve $PWD into tail-bin.
  printf '#!/bin/sh\nprintf "cwd-curl %%s\\n" "$*" >>"%s"\nexit 0\n' "$POISON_LOG" >"$CWD_TRAP/curl"
  chmod +x "$CWD_TRAP/curl"
  : >"$POISON_LOG"
  _saved_pwd=$PWD
  cd "$CWD_TRAP" || exit 1
  FAKE_PATH_TAIL="$NOCURL_BIN:" run "$sh" $FED -- --dry-run
  cd "$_saved_pwd" || exit 1
  expect "PATH isolation: trailing colon in FAKE_PATH_TAIL does not resolve \$PWD/curl" \
    bash -c '[ "$1" = 1 ] && grep -qF "needs curl" <<<"$2" && [ ! -s "$0" ]' "$POISON_LOG" "$RC" "$OUT"

  rm -rf "$POISON_BIN" "$POISON_PARU_BIN" "$NOCURL_BIN" "$CWD_TRAP" "$POISON_LOG" "$CASE/probe-omitted.sh" \
    "$CASE/root/var/lib/plasma-fusion" "$CASE/root/etc/pacman.conf" "$CASE/root/etc/pacman.d"
done

# ---------- packaging/release-assets.sh (--full-arch stamping) ----------
# Exercise packaging/release-assets.sh end to end with stand-in git and podman under the strict
# utility allowlist ($SAFE_BIN + resolved bash and install) so the test proves how releases
# actually stamp install.sh without invoking containers, host mutators, or mutating the checkout.
REL_BIN=$BASE/rel-assets-bin
REL_VER=$(tr -d '[:space:]' <"$ROOT/VERSION")
REL_ARCH_LIVE='plasma-fusion-full=https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download'
REAL_BASH=$(resolve_host_bin bash) || exit 1
REAL_INSTALL=$(resolve_host_bin install) || exit 1
rm -rf "$REL_BIN" && mkdir -p "$REL_BIN"
ln -s -- "$REAL_BASH" "$REL_BIN/bash"
ln -s -- "$REAL_INSTALL" "$REL_BIN/install"
cat >"$REL_BIN/git" <<'EOF'
#!/bin/sh
set -eu
while [ $# -gt 0 ]; do
  case $1 in
    -C) shift 2 ;;
    --no-optional-locks) shift ;;
    *) break ;;
  esac
done
case ${1:-} in
  rev-parse) echo 1111111111111111111111111111111111111111 ;;
  verify-tag|status) exit 0 ;;
  describe) printf 'v%s\n' "$FAKE_REL_VER" ;;
  log) echo 1700000000 ;;
  show) printf '%s\n' "$FAKE_REL_VER" ;;
  archive)
    prefix=''
    for a in "$@"; do
      case $a in --prefix=*) prefix=${a#--prefix=} ;; esac
    done
    top=${prefix%/}
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    mkdir -p "$tmp/$top"
    printf '%s\n' "$FAKE_REL_VER" >"$tmp/$top/VERSION"
    tar -C "$tmp" -cf - "$top"
    ;;
  *) echo "unexpected fake git command: $*" >&2; exit 2 ;;
esac
EOF
cat >"$REL_BIN/podman" <<'EOF'
#!/bin/sh
set -eu
while [ $# -gt 0 ]; do
  if [ "$1" = tools/tests/packages/deb.sh ]; then
    mkdir -p "$4"
    name=$(printf '%s' "$2" | tr ':' '_')
    : >"$4/plasma-fusion_${FAKE_REL_VER}-1~${name}.deb"
    exit 0
  fi
  shift
done
exit 0
EOF
chmod +x "$REL_BIN/git" "$REL_BIN/podman"

run_release_assets() { # OUTDIR ENV_ARGS...
  local outdir=$1
  shift
  rm -rf "$outdir"
  REL_OUT_TEXT=$(env -u PF_COPR_FEDORA -u PF_PPA_SERIES -u PF_DEB_TARGETS -u PF_FULL_FEDORA "$@" \
    PATH="$REL_BIN:$SAFE_BIN" FAKE_REL_VER="$REL_VER" \
    "$REAL_BASH" "$ROOT/packaging/release-assets.sh" "v$REL_VER" "$outdir" 2>&1)
  REL_RC=$?
}
rel_check() { # DESC CONDITION...
  local d=$1
  shift
  if "$@"; then
    ok "release-assets: $d"
  else
    bad "release-assets: $d"
    printf '      rc=%s\n%s\n' "$REL_RC" "$(sed 's/^/      /' <<<"$REL_OUT_TEXT" | tail -10)"
  fi
}
rel_has() { [ -f "$2" ] && grep -qx -- "$1" "$2"; }
rel_no_placeholder() { [ -f "$1" ] && ! grep -q '@PF_' "$1"; }
rel_sums_ok() { (cd "$1" && sha256sum -c SHA256SUMS >/dev/null 2>&1); }

REL_DEF=$BASE/rel-assets-default
run_release_assets "$REL_DEF" -u PF_FULL_ARCH
rel_check "default run exits 0" [ "$REL_RC" = 0 ]
if [ -n "$SPECPIN" ]; then
  rel_check "  offers both pinned Fedora targets" rel_has "PF_FULL_FEDORA='44 45'" "$REL_DEF/release/install.sh"
  rel_check "  stamps both KWin versions" grep -Fxq "PF_FULL_PIN='$SPECPIN $other'" "$REL_DEF/release/install.sh"
fi
rel_check "  stamps PF_FULL_ARCH='1' by default" rel_has "PF_FULL_ARCH='1'" "$REL_DEF/release/install.sh"
rel_check "  stamps the live Arch repository by default" rel_has "PF_FULL_ARCH_REPO='$REL_ARCH_LIVE'" "$REL_DEF/release/install.sh"
rel_check "  leaves no @PF_ placeholder" rel_no_placeholder "$REL_DEF/release/install.sh"
rel_check "  passes sh -n syntax check" sh -n "$REL_DEF/release/install.sh"
rel_check "  stages arch-full-restore.c alongside install.sh" [ -s "$REL_DEF/release/arch-full-restore.c" ]
rel_check "  passes sha256sum -c SHA256SUMS" rel_sums_ok "$REL_DEF/release"

REL_ON=$BASE/rel-assets-arch-1
run_release_assets "$REL_ON" PF_FULL_ARCH=1
rel_check "PF_FULL_ARCH=1 exits 0" [ "$REL_RC" = 0 ]
rel_check "  stamps PF_FULL_ARCH='1'" rel_has "PF_FULL_ARCH='1'" "$REL_ON/release/install.sh"

REL_EMPTY=$BASE/rel-assets-arch-empty
run_release_assets "$REL_EMPTY" PF_FULL_ARCH=
rel_check "PF_FULL_ARCH='' opt-out exits 0" [ "$REL_RC" = 0 ]
rel_check "  omits --full-arch (PF_FULL_ARCH='')" rel_has "PF_FULL_ARCH=''" "$REL_EMPTY/release/install.sh"

REL_ZERO=$BASE/rel-assets-arch-0
run_release_assets "$REL_ZERO" PF_FULL_ARCH=0
rel_check "PF_FULL_ARCH=0 opt-out exits 0" [ "$REL_RC" = 0 ]
rel_check "  omits --full-arch (PF_FULL_ARCH='')" rel_has "PF_FULL_ARCH=''" "$REL_ZERO/release/install.sh"

REL_BAD=$BASE/rel-assets-arch-bad
run_release_assets "$REL_BAD" PF_FULL_ARCH=bogus
rel_check "invalid PF_FULL_ARCH refuses with exit 2" [ "$REL_RC" = 2 ]
rel_check "  before staging install.sh" [ ! -e "$REL_BAD/release/install.sh" ]

if [ -r /etc/os-release ] && grep -qE '^ID="?arch"?' /etc/os-release; then
  SHNAME=release-assets
  CASE=$BASE/rel-assets-arch
  mkdir -p "$CASE/home" "$CASE/root"
  DEV='' SESSION=1 VERSIONS="plasma-workspace=6.8.4 kwin=6.8.4" KWIN_RUNNING=6.8.4 \
    PROVIDES='' EXTRA_ENV='' RELEASE='' UID_FAKE=1000
  SCRIPT=$REL_DEF/release/install.sh run "$REAL_BASH" $AUR -- --full --dry-run
  expect "stamped default installer plans --full on Arch" [ "$RC" = 0 ]
  expect "  naming [plasma-fusion-full] and the live Arch repository" \
    bash -c 'grep -qF "[plasma-fusion-full]" <<<"$0" && grep -qF "https://github.com/archledger/plasma-fusion-full-arch/releases/latest/download" <<<"$0"' "$OUT"
  expect "  changing nothing in a dry run" no_change
  SCRIPT=$REL_EMPTY/release/install.sh run "$REAL_BASH" $AUR -- --full --dry-run
  expect "PF_FULL_ARCH='' stamped installer refuses --full on Arch" [ "$RC" = 3 ]
  expect "  saying the release does not offer it there yet" has_out "does not offer the full profile on Arch yet"
  expect "  changing nothing" no_change
  SCRIPT=$REL_ZERO/release/install.sh run "$REAL_BASH" $AUR -- --full --dry-run
  expect "PF_FULL_ARCH=0 stamped installer refuses --full on Arch" [ "$RC" = 3 ]
  expect "  saying the release does not offer it there yet" has_out "does not offer the full profile on Arch yet"
  expect "  changing nothing" no_change
fi

echo "== $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
