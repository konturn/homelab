#!/bin/bash
# Keep the router's homelab checkouts at origin/main. Managed by Ansible
# (configure-homelab-services); runs from root's crontab every 5 minutes,
# output goes to syslog under the tag homelab-sync.
#
# Two kinds of checkout, two policies:
#   - OpenClaw workspaces (WORKSPACE, one path or several separated by
#     whitespace: the noah and ops agents each have one): disposable clones
#     the agents read. Hard reset to origin/main and drop untracked files.
#     The agents can write these clones, including .git/config, so root never
#     runs git in them: root's git would obey that config. Each one is synced
#     in a throwaway container instead (the gateway's own image, which has
#     git): no network, read-only root, no capabilities, as the clone's owner,
#     with only that clone mounted read-write. It fetches from MIRROR, a bare
#     repository that only root writes, fed from the router checkout below.
#   - Router checkout (/root/repos/homelab): where people and agents work and
#     run scripts/approve-root-mr.sh from. Fast-forward only, and only when it
#     is on main with no tracked changes. Untracked files, stashes, other
#     branches and worktrees are never touched. One exception: a detached HEAD
#     that is already on origin/main, with no tracked changes and no rebase,
#     merge, cherry-pick or bisect in progress, is switched back to main.
#     That is what `git checkout origin/main` leaves behind. Switching loses
#     nothing, because the commit is on main. From 2026-11-16 the checkout was
#     re-detached that way several times, each time within minutes of being
#     fixed, and the stale signal stayed severe for a week.
#
# When every checkout contains origin/main afterwards, STATE_DIR/last_ok gets
# the current UTC time. telegraf reads it (measurement homelab_repo_sync) and
# the anomaly detector's homelab_repo_sync signal flags it once it is stale,
# so a failing sync or a checkout left behind main shows up within the hour.
set -uo pipefail

WORKSPACE=${WORKSPACE:?}
ROUTER_REPO=${ROUTER_REPO:?}
STATE_DIR=${STATE_DIR:-/var/lib/homelab-repo-sync}
MIRROR=${MIRROR:-$STATE_DIR/mirror.git}
# Container whose image is used for the workspace sync (it has git).
SYNC_IMAGE_FROM=${SYNC_IMAGE_FROM:-openclaw-gateway}

# The mirror must stay readable by the workspace owners.
umask 022

log() { echo "homelab-sync: $*"; }

# A detached HEAD in the middle of one of these is someone's work in progress.
in_progress() {
    local p
    for p in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG; do
        [ -e "$(git rev-parse --git-path "$p")" ] && return 0
    done
    return 1
}

exec 9>/run/homelab-repo-sync.lock
flock -n 9 || { log "previous run still active; skipped"; exit 0; }

ok=1

# Router checkout: fast-forward only, never discard anything.
if cd "$ROUTER_REPO" && git fetch --quiet origin; then
    branch=$(git symbolic-ref --quiet --short HEAD || echo "(detached)")
    if [ "$branch" = "(detached)" ] \
        && git diff --quiet && git diff --cached --quiet \
        && git merge-base --is-ancestor HEAD origin/main \
        && ! in_progress; then
        at=$(git rev-parse --short HEAD)
        if git checkout --quiet main; then
            branch=main
            log "NOTICE: $ROUTER_REPO was detached at $at (on origin/main, no changes); switched back to main"
        else
            log "WARNING: $ROUTER_REPO is detached at $at; could not switch back to main"
        fi
    fi
    if [ "$branch" = main ] && git diff --quiet && git diff --cached --quiet; then
        git merge --ff-only --quiet origin/main || log "ERROR: fast-forward of $ROUTER_REPO failed"
    elif ! git merge-base --is-ancestor origin/main HEAD; then
        if [ "$branch" = main ]; then why="has uncommitted changes to tracked files"; else why="is on $branch"; fi
        log "WARNING: $ROUTER_REPO $why; not updating it"
    fi
    if ! git merge-base --is-ancestor origin/main HEAD; then
        log "ERROR: $ROUTER_REPO is $(git rev-list --count HEAD..origin/main) commits behind origin/main"
        ok=0
    fi
else
    log "ERROR: could not fetch in $ROUTER_REPO"
    ok=0
fi

# The mirror: root-owned, fed from the router checkout's origin/main. Only
# root's git touches it and the router checkout.
mkdir -p "$STATE_DIR"
if { [ -d "$MIRROR" ] || git init --quiet --bare "$MIRROR"; } \
    && git -C "$MIRROR" fetch --quiet "$ROUTER_REPO" +refs/remotes/origin/main:refs/heads/main; then
    :
else
    log "ERROR: could not update $MIRROR from $ROUTER_REPO"
    ok=0
fi

# Runs inside the sync container, as the clone's owner.
# shellcheck disable=SC2016  # expanded by the container's shell
WS_SYNC='set -e
umask 007
git config --file "$GIT_CONFIG_GLOBAL" safe.directory /mirror
cd /ws
git fetch --quiet /mirror +refs/heads/main:refs/remotes/origin/main
git reset --hard --quiet origin/main
git clean -fd --quiet'

# sync_workspace PATH NAME: reset one agent clone to the mirror's main.
sync_workspace() {
    local ws=$1 name=$2 real uid gid
    real=$(realpath -e -- "$ws") || { log "ERROR: $ws does not exist"; return 1; }
    if [ "$real" != "$ws" ]; then
        log "ERROR: $ws resolves to $real (symlink on the path); not syncing it"
        return 1
    fi
    if [ ! -d "$ws/.git" ] || [ -L "$ws/.git" ]; then
        log "ERROR: $ws/.git is not a directory; not syncing it"
        return 1
    fi
    uid=$(stat -c %u -- "$ws") && gid=$(stat -c %g -- "$ws") || return 1
    if [ "$uid" = 0 ]; then
        log "ERROR: $ws is owned by root; not syncing it"
        return 1
    fi
    docker rm -f "$name" >/dev/null 2>&1 || true
    docker run --rm --name "$name" --log-driver none \
        --network none --read-only --tmpfs /tmp:size=16m \
        --cap-drop ALL --security-opt no-new-privileges \
        --pids-limit 64 --memory 512m \
        --user "$uid:$gid" --entrypoint /bin/sh \
        -e HOME=/tmp -e GIT_CONFIG_NOSYSTEM=1 -e GIT_CONFIG_GLOBAL=/tmp/gitconfig \
        -e GIT_TERMINAL_PROMPT=0 \
        --mount "type=bind,src=$ws,dst=/ws" \
        --mount "type=bind,src=$MIRROR,dst=/mirror,readonly" \
        "$img" -c "$WS_SYNC"
}

# Disposable workspace clones: reset to origin/main, never as root.
if img=$(docker inspect --format '{{.Image}}' "$SYNC_IMAGE_FROM" 2>/dev/null) && [ -n "$img" ]; then
    n=0
    for ws in $WORKSPACE; do
        n=$((n + 1))
        if ! sync_workspace "$ws" "homelab-repo-sync-$n"; then
            log "ERROR: could not sync $ws"
            ok=0
        fi
    done
else
    log "ERROR: no image from container $SYNC_IMAGE_FROM; workspaces not synced"
    ok=0
fi

if [ "$ok" = 1 ]; then
    mkdir -p "$STATE_DIR"
    date -u +%Y-%m-%dT%H:%M:%SZ > "$STATE_DIR/last_ok.tmp"
    chmod 0644 "$STATE_DIR/last_ok.tmp"
    mv -f "$STATE_DIR/last_ok.tmp" "$STATE_DIR/last_ok"
    exit 0
fi
exit 1
