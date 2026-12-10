#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C

REPO_DIR="${GENTOO_SNAPSHOT_REPO:-$HOME/src/github/gentoo-mjc}"
BRANCH="${GENTOO_SNAPSHOT_BRANCH:-main}"
HOST_NAME="$(hostname -s 2>/dev/null || hostname)"
HOST_DIR="${REPO_DIR}/${HOST_NAME}"
LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/gentoo-snapshot-${USER}.lock"

NO_WAIT=0
NO_PUSH=0

usage() {
    cat <<EOF
Usage: $(basename "$0") [--no-wait] [--no-push]

One-way snapshot of Gentoo Portage, kernel, system, and hardware configuration
into ${REPO_DIR}/${HOST_NAME}/ with safe Git sync.

Options:
  --no-wait   Do not wait for an active emerge process to finish
  --no-push   Collect and commit locally without pulling or pushing to origin
  -h, --help  Show this help message
EOF
}

log() {
    printf '[gentoo-snapshot %s] %s\n' "$(date '+%F %T')" "$*"
}

while (( $# > 0 )); do
    case "$1" in
        --no-wait) NO_WAIT=1 ;;
        --no-push) NO_PUSH=1 ;;
        -h|--help) usage; exit 0 ;;
        *) log "ERROR: Unknown option: $1"; usage; exit 2 ;;
    esac
    shift
done

if ! git -C "$REPO_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    log "ERROR: ${REPO_DIR} is not a Git repository."
    exit 1
fi

# Prevent overlapping runs from systemd.path / timer / manual invocations
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
    log "Another snapshot instance is already running; exiting."
    exit 0
fi

# Wait for active emerge runs to finish so world and package updates land in one commit
if (( NO_WAIT == 0 )) && pgrep -x emerge >/dev/null 2>&1; then
    log "emerge is currently running; waiting for it to finish..."
    while pgrep -x emerge >/dev/null 2>&1; do
        sleep 10
    done
    sleep 3
fi

# Read-only directory mirror into HOST_DIR; tolerates unreadable root-only files (rsync rc 23)
sync_dir() {
    local src="$1"
    local dst="$2"
    shift 2

    [[ -d "$src" ]] || return 0
    mkdir -p "$dst"

    local rc=0
    rsync -rlt --delete --chmod=Du+rwx,Fu+rw "$@" "${src%/}/" "${dst%/}/" || rc=$?
    if (( rc != 0 && rc != 23 && rc != 24 )); then
        log "ERROR: rsync failed for ${src} (exit ${rc})"
        return "$rc"
    fi
    if (( rc == 23 )); then
        log "WARN: Skipped root-only unreadable file(s) in ${src}"
    fi
}

mkdir -p "${HOST_DIR}"/{portage,kernel,system,hardware}

# 1. Portage configuration & world sets
sync_dir /etc/portage "${HOST_DIR}/portage" \
    --exclude='gnupg/' \
    --exclude='*.key' \
    --exclude='*.pem' \
    --exclude='*.p12' \
    --exclude='*.secret' \
    --exclude='*credentials*' \
    --exclude='._cfg*' \
    --exclude='*.bak'

for f in world world_sets; do
    if [[ -r "/var/lib/portage/${f}" ]]; then
        cp "/var/lib/portage/${f}" "${HOST_DIR}/${f}"
    fi
done

# 2. Running kernel version, config, and /etc/kernel snippets
uname -a > "${HOST_DIR}/kernel/uname.txt"

if [[ -r /proc/config.gz ]]; then
    zcat /proc/config.gz > "${HOST_DIR}/kernel/config"
elif [[ -r "/boot/config-$(uname -r)" ]]; then
    cp "/boot/config-$(uname -r)" "${HOST_DIR}/kernel/config"
elif [[ -r /usr/src/linux/.config ]]; then
    cp /usr/src/linux/.config "${HOST_DIR}/kernel/config"
else
    log "WARN: No readable kernel config found (/proc/config.gz, /boot, or /usr/src/linux/.config)."
fi

sync_dir /etc/kernel "${HOST_DIR}/kernel/etc-kernel"

# 3. System configuration & Portage environment
if command -v eselect >/dev/null 2>&1; then
    eselect --colour=no profile show > "${HOST_DIR}/system/profile.txt" 2>/dev/null || true
    if eselect --colour=no repository list -i > "${HOST_DIR}/system/repos.txt" 2>/dev/null; then
        :
    else
        rm -f "${HOST_DIR}/system/repos.txt"
    fi
fi

if command -v emerge >/dev/null 2>&1; then
    # Strip volatile sync timestamps so daily runs do not commit without real config changes
    emerge --color=n --info 2>/dev/null \
        | sed '/^Timestamp of repository/d' \
        > "${HOST_DIR}/system/emerge-info.txt" || log "WARN: emerge --info returned non-zero"
fi

if command -v systemctl >/dev/null 2>&1; then
    systemctl list-unit-files --state=enabled --no-pager --no-legend \
        | sort > "${HOST_DIR}/system/enabled-units.txt" || true
fi

[[ -r /etc/fstab ]] && cp /etc/fstab "${HOST_DIR}/system/fstab"

sync_dir /etc/modprobe.d   "${HOST_DIR}/system/modprobe.d"
sync_dir /etc/sysctl.d     "${HOST_DIR}/system/sysctl.d"
sync_dir /etc/udev/rules.d "${HOST_DIR}/system/udev-rules"

# 4. Static hardware summary (filtered to avoid volatile MHz / hotplug churn)
{
    echo "=== Host ==="
    echo "Hostname: ${HOST_NAME}"
    awk '/^MemTotal:/ {print}' /proc/meminfo 2>/dev/null || true
    echo
    if command -v lscpu >/dev/null 2>&1; then
        echo "=== CPU ==="
        lscpu | grep -Ev 'MHz|BogoMIPS' || true
        echo
    fi
    if command -v lspci >/dev/null 2>&1; then
        echo "=== PCI ==="
        lspci -nn || true
        echo
    fi
    if command -v lsblk >/dev/null 2>&1; then
        echo "=== Block Devices ==="
        lsblk -d -e 7,11 -o NAME,SIZE,ROTA,TRAN,MODEL || true
    fi
} > "${HOST_DIR}/hardware/summary.txt"

# 5. Stage and commit ONLY this host's folder
cd "$REPO_DIR"

GIT_ID=()
git config user.name  >/dev/null 2>&1 || GIT_ID+=(-c "user.name=${HOST_NAME} gentoo-snapshot")
git config user.email >/dev/null 2>&1 || GIT_ID+=(-c "user.email=${USER}@${HOST_NAME}.local")

git add -A -- "$HOST_NAME"

if ! git diff --cached --quiet -- "$HOST_NAME"; then
    changed_areas="$(
        git diff --cached --name-only -- "$HOST_NAME" \
            | awk -F/ '{print $2}' \
            | sort -u \
            | paste -sd ',' - \
            | sed 's/,/, /g'
    )"
    commit_msg="${HOST_NAME}: snapshot (${changed_areas})"
    git "${GIT_ID[@]}" commit -m "$commit_msg" -- "$HOST_NAME"
    log "Committed: ${commit_msg}"
else
    log "No local changes detected for ${HOST_NAME}."
fi

if (( NO_PUSH == 1 )); then
    log "--no-push set; skipping remote sync."
    exit 0
fi

# 6. Pull other hosts' folders and push this host's commits (offline-safe)
remote_rc=0
remote_ref="$(git ls-remote --heads origin "$BRANCH" 2>&1)" || remote_rc=$?
if (( remote_rc != 0 )); then
    log "WARN: Cannot reach origin (offline or SSH issue); local commits preserved."
    exit 0
fi

if [[ -n "$remote_ref" ]]; then
    if ! git pull --rebase --autostash origin "$BRANCH"; then
        git rebase --abort 2>/dev/null || true
        log "ERROR: Rebase conflict while pulling origin/${BRANCH}; aborted cleanly."
        exit 1
    fi

    ahead="$(git rev-list --count "origin/${BRANCH}..HEAD")"
    if (( ahead > 0 )); then
        git push origin "$BRANCH"
        log "Pushed ${ahead} commit(s) to origin/${BRANCH}."
    else
        log "Repository is already up to date with origin/${BRANCH}."
    fi
else
    # First push to an empty GitHub repository
    if git rev-parse --verify HEAD >/dev/null 2>&1; then
        git push -u origin "$BRANCH"
        log "Initialised remote branch origin/${BRANCH}."
    fi
fi