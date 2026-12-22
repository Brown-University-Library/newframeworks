#!/usr/bin/env bash
# Runs on Reclaim from cron. Copies the built site from the repo's `deploy`
# branch into public_html whenever that branch changes.
#
#   bash ~/site-pull.sh --dry-run    list what would change, touch nothing in public_html
#   bash ~/site-pull.sh              deploy if there is something new
set -euo pipefail
umask 022
export PATH="/usr/local/cpanel/3rdparty/lib/path-bin:$PATH"  # cPanel's git; cron's PATH lacks it

REPO="https://github.com/Brown-University-Library/newframeworks.git"
CLONE="$HOME/site-deploy"
DEST="$HOME/public_html/"
STAMP="$HOME/.site-deploy.last"   # last commit copied successfully

DRY=""
if [ "${1:-}" = "--dry-run" ]; then DRY="--dry-run"; fi

exec 9> "$HOME/.site-deploy.lock"
flock -n 9 || exit 0              # a previous run is still going

[ -d "$CLONE/.git" ] || git clone -q --depth 1 --single-branch --branch deploy "$REPO" "$CLONE"
git -C "$CLONE" fetch -q --depth 1 origin deploy
NEW="$(git -C "$CLONE" rev-parse FETCH_HEAD)"
if [ -z "$DRY" ] && [ "$NEW" = "$(cat "$STAMP" 2>/dev/null || true)" ]; then exit 0; fi
git -C "$CLONE" checkout -q --force --detach "$NEW"

# --delete with an empty or broken build would wipe the site.
if [ ! -s "$CLONE/index.html" ] || [ ! -d "$CLONE/docs" ]; then
  echo "$(date -u +%FT%TZ) REFUSED $NEW: index.html or docs/ missing" >&2
  exit 1
fi

echo "$(date -u +%FT%TZ) ${DRY:-deploy} $NEW"
rsync -rlc --delete $DRY --itemize-changes \
  --exclude '/.git' \
  --exclude '.well-known/' \
  --exclude 'cgi-bin/' \
  --exclude '.htaccess' \
  "$CLONE/" "$DEST"

# Written only after a successful copy, so a failed one is retried next time.
if [ -z "$DRY" ]; then echo "$NEW" > "$STAMP"; fi
