#!/usr/bin/env bash
#
# Mirror LadybirdBrowser/ladybird into this repository.
#
#   branches : master + release/*   (strict, including deletions)
#   tags     : all upstream tags are mirrored; an upstream tag deletion is
#              applied only to tags this job previously mirrored. Tags the
#              user created themselves are never deleted.
#   releases : create/update notes + assets (never deletes releases)
#   untouched: main and every branch that is not master / release/*
#
# Upstream pull refs (refs/pull/*) are intentionally NOT fetched. A plain
# `git clone --mirror` would download >13k PR refs from this repository.
#
set -Eeuo pipefail
export LC_ALL=C

UPSTREAM_REPO="${UPSTREAM_REPO:-LadybirdBrowser/ladybird}"
UPSTREAM_URL="${UPSTREAM_URL:-https://github.com/${UPSTREAM_REPO}.git}"
TARGET_REPO="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"
: "${GITHUB_TOKEN:?GITHUB_TOKEN is not set}"
TARGET_URL="${TARGET_URL:-https://x-access-token:${GITHUB_TOKEN}@github.com/${TARGET_REPO}.git}"
export GH_TOKEN="${GH_TOKEN:-$GITHUB_TOKEN}"

DRY_RUN="${DRY_RUN:-false}"
WORK="${RUNNER_TEMP:-/tmp}/ladybird-mirror.git"
STATE_DIR="${GITHUB_WORKSPACE:-.}/state"
STATE_FILE="${STATE_DIR}/last-run.json"
MIRRORED_TAGS_FILE="${STATE_DIR}/mirrored-tags.json"
HEARTBEAT_SECONDS=$((30 * 24 * 3600))
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR" "$WORK"' EXIT

CHANGED=0
SUMMARY=""

log() { printf '%s\n' "$*"; }
sum() { SUMMARY+="$*"$'\n'; log "$*"; }
die() { log "ERROR: $*"; exit 1; }

# ---------------------------------------------------------------- upstream ---

log "Fetching ${UPSTREAM_REPO} ..."
rm -rf "$WORK"
git init -q --bare "$WORK"
git -C "$WORK" remote add upstream "$UPSTREAM_URL"
git -C "$WORK" config --add remote.upstream.fetch '+refs/heads/*:refs/heads/*'
git -C "$WORK" config --add remote.upstream.fetch '+refs/tags/*:refs/tags/*'
git -C "$WORK" fetch -q --prune --prune-tags upstream

# ---------------------------------------------------------------- snapshots ---

FORK_REFS=$(GIT_TERMINAL_PROMPT=0 git ls-remote --heads --tags "$TARGET_URL")

up_sha() { git -C "$WORK" rev-parse --verify -q "$1" || true; }
fork_sha() { awk -v ref="$1" '$2 == ref { print $1; exit }' <<<"$FORK_REFS"; }

UP_RELEASE_BRANCHES=$(git -C "$WORK" for-each-ref --format='%(refname:strip=2)' 'refs/heads/release/*' | sort)
FORK_RELEASE_BRANCHES=$(awk '{print $2}' <<<"$FORK_REFS" | sed -n 's#^refs/heads/##p' | grep '^release/' | sort -u || true)
UP_TAGS=$(git -C "$WORK" for-each-ref --format='%(refname:strip=2)' 'refs/tags' | sort)
FORK_TAGS=$(awk '{print $2}' <<<"$FORK_REFS" | sed -n 's#^refs/tags/##p' | sed 's/\^{}//' | sort -u)

# ------------------------------------------------------------------ report ---

report_head() {
  local name="$1" u f
  u=$(up_sha "refs/heads/$name")
  f=$(fork_sha "refs/heads/$name")
  if [ -z "$u" ]; then
    return 0
  fi
  if [ -z "$f" ]; then
    sum "- \`$name\`: **new branch**"
    CHANGED=1
    return 0
  fi
  if [ "$u" = "$f" ]; then
    sum "- \`$name\`: up to date"
    return 0
  fi
  CHANGED=1
  if git -C "$WORK" cat-file -e "${f}^{commit}" 2>/dev/null \
     && git -C "$WORK" merge-base --is-ancestor "$f" "$u"; then
    sum "- \`$name\`: +$(git -C "$WORK" rev-list --count "$f..$u") commits"
  else
    sum "- \`$name\`: **rewritten** (\`${f:0:8}\` → \`${u:0:8}\`)"
  fi
}

report_head master
while IFS= read -r branch; do
  if [ -n "$branch" ]; then
    report_head "$branch"
  fi
done <<<"$UP_RELEASE_BRANCHES"

while IFS= read -r tag; do
  if [ -z "$tag" ]; then
    continue
  fi
  u=$(up_sha "refs/tags/$tag")
  f=$(fork_sha "refs/tags/$tag")
  if [ -z "$f" ]; then
    sum "- tag \`$tag\`: **new**"
    CHANGED=1
  elif [ "$f" != "$u" ]; then
    sum "- tag \`$tag\`: **updated**"
    CHANGED=1
  fi
done <<<"$UP_TAGS"

DEL_BRANCHES=$(comm -13 \
  <(printf '%s\n' "$UP_RELEASE_BRANCHES" | sed '/^$/d') \
  <(printf '%s\n' "$FORK_RELEASE_BRANCHES" | sed '/^$/d'))

# Only tags that this job previously mirrored may be deleted. Tags created by
# the user (or any tag we never adopted) are never touched.
MANAGED_TAGS=""
if [ -f "$MIRRORED_TAGS_FILE" ]; then
  MANAGED_TAGS=$(jq -r '.tags[]?' "$MIRRORED_TAGS_FILE" 2>/dev/null | sort -u || true)
else
  # First run: adopt the current upstream tags. Delete nothing on init.
  MANAGED_TAGS="$UP_TAGS"
fi
FORK_MANAGED_TAGS=$(comm -12 \
  <(printf '%s\n' "$FORK_TAGS" | sed '/^$/d' | sort) \
  <(printf '%s\n' "$MANAGED_TAGS" | sed '/^$/d' | sort))
DEL_TAGS=$(comm -13 \
  <(printf '%s\n' "$UP_TAGS" | sed '/^$/d' | sort) \
  <(printf '%s\n' "$FORK_MANAGED_TAGS" | sed '/^$/d' | sort))

while IFS= read -r branch; do
  if [ -n "$branch" ]; then
    sum "- \`$branch\`: **deleted upstream**"
    CHANGED=1
  fi
done <<<"$DEL_BRANCHES"

while IFS= read -r tag; do
  if [ -n "$tag" ]; then
    sum "- tag \`$tag\`: **deleted upstream**"
    CHANGED=1
  fi
done <<<"$DEL_TAGS"

# -------------------------------------------------------------------- push ---

PUSH_REFS=('+refs/heads/master:refs/heads/master')
if [ -n "$UP_RELEASE_BRANCHES" ]; then
  PUSH_REFS+=('+refs/heads/release/*:refs/heads/release/*')
fi
if [ -n "$UP_TAGS" ]; then
  PUSH_REFS+=('+refs/tags/*:refs/tags/*')
fi

if [ "$DRY_RUN" = "true" ]; then
  log "[dry-run] would push: ${PUSH_REFS[*]}"
else
  log "Pushing branches and tags ..."
  git -C "$WORK" push --force "$TARGET_URL" "${PUSH_REFS[@]}"

  while IFS= read -r branch; do
    if [ -n "$branch" ]; then
      log "Deleting branch $branch"
      git -C "$WORK" push "$TARGET_URL" --delete "refs/heads/$branch" \
        || log "WARN: failed to delete branch $branch"
    fi
  done <<<"$DEL_BRANCHES"

  TAG_PRUNE_FAILED=0
  while IFS= read -r tag; do
    if [ -n "$tag" ]; then
      log "Deleting tag $tag"
      if ! git -C "$WORK" push "$TARGET_URL" --delete "refs/tags/$tag"; then
        log "WARN: failed to delete tag $tag"
        TAG_PRUNE_FAILED=1
      fi
    fi
  done <<<"$DEL_TAGS"

  # Record the upstream tag set as "managed". If a deletion failed, keep the
  # previous list so the next run retries it.
  if [ "${TAG_PRUNE_FAILED:-0}" = "0" ]; then
    mkdir -p "$STATE_DIR"
    printf '%s\n' "$UP_TAGS" \
      | jq -R -s 'split("\n") | map(select(length > 0)) | {tags: .}' \
      > "$MIRRORED_TAGS_FILE"
  fi
fi

# ---------------------------------------------------------------- releases ---

fetch_upstream_releases() {
  local url="https://api.github.com/repos/${UPSTREAM_REPO}/releases?per_page=100"
  local out="[]" page header
  while [ -n "$url" ]; do
    header="$TMP_DIR/link-headers.txt"
    page=$(curl -fsSL --retry 3 -D "$header" \
      -H 'Accept: application/vnd.github+json' \
      -H 'X-GitHub-Api-Version: 2022-11-28' "$url")
    out=$(jq -c --argjson acc "$out" '$acc + .' <<<"$page")
    if [ -f "$header" ]; then
      url=$(grep -i '^link:' "$header" \
        | sed -n 's/.*<\([^>]*\)>; rel="next".*/\1/p' | head -1 || true)
    else
      url=""
    fi
  done
  printf '%s' "$out"
}

sync_release_assets() {
  local tag="$1" upstream_release="$2"
  local upstream_assets fork_release fork_assets
  upstream_assets=$(jq -c '.assets[]?' <<<"$upstream_release")
  if [ -z "$upstream_assets" ]; then
    return 0
  fi
  fork_release=$(gh api "repos/${TARGET_REPO}/releases/tags/${tag}" 2>/dev/null || true)
  if [ -z "$fork_release" ]; then
    return 0
  fi
  fork_assets=$(jq -c '.assets' <<<"$fork_release")
  local asset_dir="$TMP_DIR/assets-${tag//\//_}"
  mkdir -p "$asset_dir"
  while IFS= read -r asset; do
    if [ -z "$asset" ]; then
      continue
    fi
    local asset_name asset_size existing
    asset_name=$(jq -r '.name' <<<"$asset")
    asset_size=$(jq -r '.size' <<<"$asset")
    existing=$(jq -c --arg n "$asset_name" \
      'map(select(.name == $n)) | first // empty' <<<"$fork_assets")
    if [ -n "$existing" ] && [ "$(jq -r '.size' <<<"$existing")" = "$asset_size" ]; then
      continue
    fi
    sum "- asset \`$tag/$asset_name\`: **uploaded**"
    CHANGED=1
    if [ "$DRY_RUN" = "true" ]; then
      continue
    fi
    curl -fsSL --retry 3 -o "$asset_dir/$asset_name" \
      "$(jq -r '.browser_download_url' <<<"$asset")"
    gh release upload "$tag" "$asset_dir/$asset_name" \
      --repo "$TARGET_REPO" --clobber >/dev/null
  done <<<"$upstream_assets"
}

log "Fetching releases ..."
UP_RELEASES=$(fetch_upstream_releases)
FORK_RELEASES=$(gh api --paginate \
  "repos/${TARGET_REPO}/releases?per_page=100" | jq -s 'add // []')

# GitHub ignores target_commitish when the tag already exists, and the
# installation token may reject a commit that is not reachable from a branch
# (returns "Resource not accessible by integration"). Omitting it lets the
# release follow the existing tag.
api_write() {
  local method="$1" endpoint="$2" payload="$3" attempt err
  for attempt in 1 2 3; do
    if printf '%s' "$payload" \
      | gh api -X "$method" "$endpoint" --input - >/dev/null 2>"$TMP_DIR/gh.err"; then
      return 0
    fi
    err=$(cat "$TMP_DIR/gh.err" 2>/dev/null || true)
    log "WARN: $method $endpoint failed (attempt $attempt/3): $err"
    if grep -q 'already_exists' <<<"$err"; then
      return 0
    fi
    sleep $((attempt * 5))
  done
  return 1
}

while IFS= read -r release; do
  if [ -z "$release" ]; then
    continue
  fi
  tag=$(jq -r '.tag_name' <<<"$release")
  release_name=$(jq -r '.name // ""' <<<"$release")
  release_body=$(jq -r '.body // ""' <<<"$release")
  prerelease=$(jq -r '.prerelease' <<<"$release")

  if ! git -C "$WORK" rev-parse --verify -q "refs/tags/${tag}^{commit}" >/dev/null; then
    sum "- release \`$tag\`: skipped (tag not found upstream)"
    continue
  fi

  existing=$(jq -c --arg t "$tag" \
    'map(select(.tag_name == $t)) | first // empty' <<<"$FORK_RELEASES")

  if [ -z "$existing" ]; then
    sum "- release \`$tag\`: **created**"
    CHANGED=1
    if [ "$DRY_RUN" != "true" ]; then
      payload=$(jq -n \
        --arg tag "$tag" --arg name "$release_name" --arg body "$release_body" \
        --argjson pre "$prerelease" \
        '{tag_name:$tag, name:$name, body:$body, prerelease:$pre, draft:false}')
      api_write POST "repos/${TARGET_REPO}/releases" "$payload"
    fi
  else
    release_id=$(jq -r '.id' <<<"$existing")
    if [ "$(jq -r '.name // ""' <<<"$existing")" != "$release_name" ] \
       || [ "$(jq -r '.body // ""' <<<"$existing")" != "$release_body" ] \
       || [ "$(jq -r '.prerelease' <<<"$existing")" != "$prerelease" ] \
       || [ "$(jq -r '.draft' <<<"$existing")" != "false" ]; then
      sum "- release \`$tag\`: **updated**"
      CHANGED=1
      if [ "$DRY_RUN" != "true" ]; then
        payload=$(jq -n \
          --arg name "$release_name" --arg body "$release_body" \
          --argjson pre "$prerelease" \
          '{name:$name, body:$body, prerelease:$pre, draft:false}')
        api_write PATCH "repos/${TARGET_REPO}/releases/${release_id}" "$payload"
      fi
    fi
  fi

  sync_release_assets "$tag" "$release"
done < <(jq -c '.[]' <<<"$UP_RELEASES")

# ------------------------------------------------------------------- state ---

if [ "$DRY_RUN" != "true" ]; then
  STATE_LAST=0
  if [ -f "$STATE_FILE" ]; then
    STATE_TS=$(jq -r '.timestamp // empty' "$STATE_FILE" 2>/dev/null || true)
    if [ -n "$STATE_TS" ]; then
      STATE_LAST=$(date -u -d "$STATE_TS" +%s 2>/dev/null || echo 0)
    fi
  fi
  NOW=$(date +%s)
  if [ "$CHANGED" = "1" ] || [ $((NOW - STATE_LAST)) -ge "$HEARTBEAT_SECONDS" ]; then
    mkdir -p "$STATE_DIR"
    jq -n \
      --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      --arg upstream "$UPSTREAM_REPO" \
      --arg master "$(up_sha refs/heads/master)" \
      --argjson changed "$([ "$CHANGED" = "1" ] && echo true || echo false)" \
      '{timestamp:$ts, upstream:$upstream, master:$master, changed:$changed}' \
      > "$STATE_FILE"
    log "State updated."
  fi
fi

# ----------------------------------------------------------------- summary ---

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "## Ladybird mirror sync — $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo
    if [ "$DRY_RUN" = "true" ]; then
      echo "**DRY RUN** — nothing was written."
      echo
    fi
    printf '%s' "$SUMMARY"
  } >> "$GITHUB_STEP_SUMMARY"
fi

log "Done (changed=$CHANGED, dry_run=$DRY_RUN)."
