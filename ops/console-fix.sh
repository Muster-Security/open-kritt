#!/usr/bin/env bash
# Paste this whole block into the DigitalOcean web console on droplet muster-kritt.
# Do not SSH. Do not open port 22. Do not re-run scan 240782 from this script.
# Idempotent. Clears caches only. Leaves Postgres, .data credentials, and named volumes.

bash -s <<'KRITT_CONSOLE_FIX'
set -euo pipefail

TARGET_SHA="ba3106c56c7c5b97d34f7b32c27b83076a9da404"
REPO_DIR="/root/open-kritt"
COMPOSE_FILE="docker-compose.yml"
ENGINE_SERVICE="engine"
BACKEND_SERVICE="backend"
COMPOSE_SERVICES=(frontend backend engine executor-view db)

step() {
  printf '\n======== %s ========\n' "$1"
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1
}

bytes_to_gib() {
  awk -v b="$1" 'BEGIN { printf "%.1f", b / 1024 / 1024 / 1024 }'
}

root_fs_bytes() {
  df -B1 --output=size / | awk 'NR==2 { print $1 }'
}

root_source() {
  findmnt -n -o SOURCE /
}

split_root_disk() {
  local src="$1"
  if [[ "$src" =~ ^(/dev/nvme[0-9]+n[0-9]+)p([0-9]+)$ ]]; then
    ROOT_DISK="${BASH_REMATCH[1]}"
    ROOT_PART="${BASH_REMATCH[2]}"
  elif [[ "$src" =~ ^(/dev/[a-z]+)([0-9]+)$ ]]; then
    ROOT_DISK="${BASH_REMATCH[1]}"
    ROOT_PART="${BASH_REMATCH[2]}"
  else
    echo "Could not parse root device: $src" >&2
    return 1
  fi
}

compose() {
  # Match the live droplet: plain `docker compose` from the repo root so an
  # existing docker-compose.override.yml stays in effect.
  (cd "$REPO_DIR" && docker compose "$@")
}

clear_dir_contents() {
  local dir="$1"
  if [[ ! -d "$dir" ]]; then
    echo "Skip missing cache dir: $dir"
    return 0
  fi
  echo "Clearing cache contents in $dir"
  find "$dir" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
}

step "0. Preconditions"
if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run this block as root in the DigitalOcean web console." >&2
  exit 1
fi
if [[ ! -d "$REPO_DIR/.git" ]]; then
  echo "Expected git checkout at $REPO_DIR" >&2
  exit 1
fi
if [[ ! -f "$REPO_DIR/$COMPOSE_FILE" ]]; then
  echo "Expected compose file $REPO_DIR/$COMPOSE_FILE" >&2
  exit 1
fi
need_cmd docker
need_cmd git
need_cmd findmnt
need_cmd df
need_cmd lsblk

step "1. Disk and Docker inventory"
echo "--- df -h ---"
df -h
echo "--- lsblk ---"
lsblk
echo "--- docker system df ---"
docker system df

step "2. Grow root partition and filesystem if still about 80 GB"
ROOT_SRC="$(root_source)"
split_root_disk "$ROOT_SRC"
FS_BYTES="$(root_fs_bytes)"
DISK_BYTES="$(lsblk -b -n -d -o SIZE "$ROOT_DISK")"
PART_BYTES="$(lsblk -b -n -o SIZE "$ROOT_SRC")"
FS_GIB="$(bytes_to_gib "$FS_BYTES")"
DISK_GIB="$(bytes_to_gib "$DISK_BYTES")"
PART_GIB="$(bytes_to_gib "$PART_BYTES")"
echo "Root source: $ROOT_SRC"
echo "Root filesystem: ${FS_GIB} GiB"
echo "Root partition: ${PART_GIB} GiB"
echo "Parent disk: ${DISK_GIB} GiB"

# Grow when the root filesystem is still about 80 GB, or when the resized disk
# is more than 10 GiB larger than the filesystem. Skip when already grown.
NEED_GROW=0
if awk -v disk="$DISK_BYTES" -v fs="$FS_BYTES" 'BEGIN { exit !(disk > fs + 10 * 1024 * 1024 * 1024) }'; then
  NEED_GROW=1
  echo "Root filesystem is smaller than the parent disk. Growing online."
else
  echo "Root filesystem already fills the parent disk. Skip grow."
fi

if [[ "$NEED_GROW" -eq 1 ]]; then
  if ! need_cmd growpart; then
    echo "Installing growpart from cloud-guest-utils"
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y cloud-guest-utils
  fi
  echo "Growing partition $ROOT_DISK $ROOT_PART online"
  set +e
  growpart "$ROOT_DISK" "$ROOT_PART"
  grow_status=$?
  set -e
  # growpart: 0 grown, 1 NOCHANGE (already grown), 2 failure.
  if [[ "$grow_status" -eq 1 ]]; then
    echo "growpart reported NOCHANGE. Continuing to filesystem resize."
  elif [[ "$grow_status" -ne 0 ]]; then
    echo "growpart failed with exit $grow_status" >&2
    exit "$grow_status"
  fi
  FSTYPE="$(findmnt -n -o FSTYPE /)"
  case "$FSTYPE" in
    ext2|ext3|ext4)
      echo "Resizing $FSTYPE on $ROOT_SRC with resize2fs"
      resize2fs "$ROOT_SRC"
      ;;
    xfs)
      echo "Resizing xfs on / with xfs_growfs"
      xfs_growfs /
      ;;
    *)
      echo "Unsupported root filesystem type: $FSTYPE" >&2
      exit 1
      ;;
  esac
  echo "--- df -h after grow ---"
  df -h /
else
  echo "Grow skipped."
fi

step "3. Clear stale checkout caches and dangling Docker images"
echo "Leaving customer data, Postgres, credentials, and named volumes untouched."
clear_dir_contents /checkout-cache
clear_dir_contents "$REPO_DIR/.data/engine/checkout-cache"
clear_dir_contents "$REPO_DIR/.data/engine/checkout-cache-persist"
if docker inspect open-kritt-engine >/dev/null 2>&1; then
  echo "Clearing in-container /checkout-cache if it is a writable cache mount"
  docker exec open-kritt-engine sh -c 'if [ -d /checkout-cache ]; then find /checkout-cache -mindepth 1 -maxdepth 1 -exec rm -rf {} +; fi' || true
fi
echo "Pruning dangling Docker images only"
docker image prune -f
echo "--- df -h after cache clear ---"
df -h /
echo "--- docker system df after cache clear ---"
docker system df

step "4. Pull open-kritt at $TARGET_SHA and rebuild engine"
cd "$REPO_DIR"
echo "Current HEAD: $(git rev-parse HEAD)"
git remote -v
if [[ -n "$(git status --porcelain)" ]]; then
  STASH_NAME="console-fix-pre-${TARGET_SHA:0:7}-$(date -u +%Y%m%dT%H%M%SZ)"
  echo "Stashing local checkout changes as $STASH_NAME"
  git stash push -u -m "$STASH_NAME"
fi
git fetch origin main
if ! git cat-file -e "${TARGET_SHA}^{commit}" 2>/dev/null; then
  git fetch origin "$TARGET_SHA"
fi
git checkout --detach "$TARGET_SHA"
HEAD_NOW="$(git rev-parse HEAD)"
if [[ "$HEAD_NOW" != "$TARGET_SHA" ]]; then
  echo "Checkout mismatch: $HEAD_NOW" >&2
  exit 1
fi
echo "Checked out $HEAD_NOW"
if ! grep -q "detect_remote_object_format" engine/open_kritt_engine/repository.py; then
  echo "SHA-256 clone fix is missing from the checked out engine source." >&2
  exit 1
fi

echo "Rebuilding and restarting $ENGINE_SERVICE and $BACKEND_SERVICE from $COMPOSE_FILE"
echo "Backend is rebuilt with the engine because ba3106c also adds /api/storage."
compose up -d --build --no-deps "$ENGINE_SERVICE" "$BACKEND_SERVICE"

echo "Restoring unless-stopped restart policy used on this droplet"
for s in "${COMPOSE_SERVICES[@]}"; do
  cid="$(compose ps -q "$s" || true)"
  if [[ -n "$cid" ]]; then
    docker update --restart unless-stopped "$cid" >/dev/null
  fi
done

step "5. Final health check"
echo "--- compose ps ---"
compose ps
echo "--- git ---"
git rev-parse HEAD
git log -1 --oneline
echo "--- local backend health ---"
ok=0
for i in $(seq 1 30); do
  if curl -fsS http://127.0.0.1:3002/api/health; then
    echo
    ok=1
    break
  fi
  sleep 2
done
if [[ "$ok" -ne 1 ]]; then
  echo "Backend health check failed on 127.0.0.1:3002/api/health" >&2
  compose logs --tail=80 "$ENGINE_SERVICE" "$BACKEND_SERVICE" || true
  exit 1
fi
echo "--- local /api/storage ---"
if curl -fsS http://127.0.0.1:3002/api/storage; then
  echo
else
  echo "Local /api/storage did not return success. Backend may still be starting." >&2
  exit 1
fi
echo "--- engine SHA-256 clone helper ---"
compose exec -T "$ENGINE_SERVICE" python -c 'from open_kritt_engine.repository import detect_remote_object_format; print("sha256 clone helper import ok")'
echo "--- public HTTPS gate ---"
code="$(curl -s -o /dev/null -w '%{http_code}' https://kritt.mustersecurity.com/api/health || true)"
echo "Unauthenticated https://kritt.mustersecurity.com/api/health -> HTTP $code (expect 401)"
echo "--- df -h ---"
df -h
echo "--- lsblk ---"
lsblk
echo "--- docker system df ---"
docker system df
echo
echo "Console fix finished. Scan 240782 was not re-run."
echo "After this health check, re-run scan 240782 from the dashboard."
KRITT_CONSOLE_FIX
