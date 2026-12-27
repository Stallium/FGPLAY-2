#!/bin/bash
# Publishes a snapshot of a local commit to FGplay's GitHub repository.
#
# The published history is a chain of snapshots, one for each version. Before
# pushing, the trees are checked against a list of paths and for paths into the
# home folder of whoever runs the script. The two engine submodules
# are published the same way, as branches of the same repository
# (engine/mkxp-z-apple-mobile, engine/mkxp-z), and the published superproject
# points at those engine snapshots. On an empty repository each branch starts
# with its own snapshot.
#
# The music and sounds are left out (LICENSING.md): they may be heard in the
# app but not offered as files. The project is published without them too, so
# that it builds as it is. The picture in mkxp-z's readme, of a commercial game,
# is left out as well.
#
# Usage: Scripts/dev/publish-snapshot.sh [--dry-run] <source-ref> "<message>"
#   source-ref  local commit to publish, e.g. fgplay2/main
# Env:  FGPLAY_PUBLISH_REMOTE  (default git@github.com:Stallium/FGPLAY-2.git)
#       FGPLAY_PUBLISH_NAME / FGPLAY_PUBLISH_EMAIL  author of the snapshots
#       FGPLAY_PUBLISH_DENYLIST  file of path regexes that must never be published
#                                (default $FGPLAY_KEEP/privado/publish-denylist.txt)
set -euo pipefail
source "$(dirname "$0")/env.sh"
DRY=0
if [[ "${1:-}" == --dry-run ]]; then DRY=1; shift; fi
SOURCE="${1:?source ref, e.g. fgplay2/main}"
MESSAGE="${2:?commit message}"
REMOTE="${FGPLAY_PUBLISH_REMOTE:-git@github.com:Stallium/FGPLAY-2.git}"
export GIT_AUTHOR_NAME="${FGPLAY_PUBLISH_NAME:-Álvaro D.}"
export GIT_AUTHOR_EMAIL="${FGPLAY_PUBLISH_EMAIL:-160176694+Stallium@users.noreply.github.com}"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
cd "$FGPLAY_REPO"
SOURCE_SHA="$(git rev-parse --verify "$SOURCE^{commit}")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fgplay-publish.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# Paths that must never be published, one extended regex per line, kept
# outside the repository. Without the file only the home-folder check runs.
DENYLIST="${FGPLAY_PUBLISH_DENYLIST:-$FGPLAY_KEEP/privado/publish-denylist.txt}"
FORBIDDEN=""
if [[ -f "$DENYLIST" ]]; then
  FORBIDDEN="$(grep -v -E '^[[:space:]]*(#|$)' "$DENYLIST" | paste -sd'|' -)"
else
  echo "warning: no deny list at $DENYLIST" >&2
fi

fetch_published() { # repo branch -> sha of the published branch, or empty
  if git -C "$1" fetch -q "$REMOTE" "+refs/heads/$2:refs/publish/$2" 2>/dev/null; then
    git -C "$1" rev-parse "refs/publish/$2"
  fi
}

snapshot() { # repo tree parent message -> commit (reuses parent if unchanged)
  local repo="$1" tree="$2" parent="$3" message="$4"
  if [[ -n "$parent" && "$(git -C "$repo" rev-parse "$parent^{tree}")" == "$tree" ]]; then
    echo "$parent"; return
  fi
  if [[ -n "$parent" ]]; then
    git -C "$repo" commit-tree "$tree" -p "$parent" -m "$message"
  else
    git -C "$repo" commit-tree "$tree" -m "$message"
  fi
}

check_tree() { # repo tree label
  local bad mode type sha path
  # A symbolic link stores its target as its content: an absolute target
  # would publish a path on this Mac (git grep does not read links).
  while read -r mode type sha path; do
    [[ "$mode" == 120000 ]] || continue
    if [[ "$(git -C "$1" cat-file -p "$sha")" == /* ]]; then
      echo "Refusing to publish $3: link $path points at an absolute path" >&2; exit 3
    fi
  done < <(git -C "$1" ls-tree -r "$2")
  [[ -n "$FORBIDDEN" ]] || return 0
  bad="$(git -C "$1" ls-tree -r --name-only "$2" | grep -E "$FORBIDDEN" || true)"
  [[ -z "$bad" ]] || { echo "Refusing to publish $3: denied paths present:" >&2; echo "$bad" >&2; exit 3; }
}

without_screenshot() { # repo tree -> the same tree without that picture
  local index="$WORK/engine-index" readme
  git -C "$1" cat-file -e "$2:screenshot.png" 2>/dev/null || { echo "$2"; return; }
  GIT_INDEX_FILE="$index" git -C "$1" read-tree "$2"
  GIT_INDEX_FILE="$index" git -C "$1" rm -q --cached screenshot.png
  readme="$(git -C "$1" show "$2:README.md" | grep -v -F 'src="screenshot.png' | git -C "$1" hash-object -w --stdin)"
  GIT_INDEX_FILE="$index" git -C "$1" update-index --cacheinfo "100644,$readme,README.md"
  GIT_INDEX_FILE="$index" git -C "$1" write-tree
  rm -f "$index"
}

published_key() { printf '%s' "$1" | tr -c 'A-Za-z0-9' '_'; } # bash 3.2 has no maps
ENGINES=("ThirdParty/mkxp-z-apple-mobile:engine/mkxp-z-apple-mobile" "ThirdParty/mkxp-z:engine/mkxp-z")
for entry in "${ENGINES[@]}"; do
  path="${entry%%:*}" branch="${entry#*:}"
  repo="$FGPLAY_REPO/$path"
  local_sha="$(git rev-parse "$SOURCE_SHA:$path")"
  tree="$(without_screenshot "$repo" "$(git -C "$repo" rev-parse "$local_sha^{tree}")")"
  check_tree "$repo" "$tree" "$path"
  parent="$(fetch_published "$repo" "$branch")"
  published="$(snapshot "$repo" "$tree" "$parent" "$MESSAGE ($path)")"
  printf -v "PUBLISHED_$(published_key "$path")" '%s' "$published"
  echo "$path: local ${local_sha:0:8} -> published ${published:0:8} (branch $branch)"
done

# Superproject tree with the gitlinks pointing at the published engines.
export GIT_INDEX_FILE="$WORK/index"
git read-tree "$SOURCE_SHA"
for entry in "${ENGINES[@]}"; do
  path="${entry%%:*}"
  key="PUBLISHED_$(published_key "$path")"
  git update-index --cacheinfo "160000,${!key},$path"
done
SOUNDS="Sources/FGDesignShared/Sounds"
PROJECT="FGplay.xcodeproj/project.pbxproj"
git ls-tree --name-only "$SOURCE_SHA:$SOUNDS" 2>/dev/null > "$WORK/sounds" || true
if [[ -s "$WORK/sounds" ]]; then
  git rm -r -q --cached "$SOUNDS"
  # Each entry of the project takes one line.
  git show "$SOURCE_SHA:$PROJECT" | grep -v -F -f "$WORK/sounds" > "$WORK/project"
  git update-index --cacheinfo "100644,$(git hash-object -w "$WORK/project"),$PROJECT"
  echo "left out: $(wc -l < "$WORK/sounds" | tr -d ' ') sounds"
fi
TREE="$(git write-tree)"
unset GIT_INDEX_FILE
check_tree "$FGPLAY_REPO" "$TREE" "superproject"
# Paths into this Mac's home folder would publish private names and layout.
if git grep -q -I -F "$HOME/" "$TREE" -- .; then
  echo "Refusing to publish: paths into $HOME in:" >&2
  git grep -l -I -F "$HOME/" "$TREE" -- . >&2; exit 3
fi
MAIN_PARENT="$(fetch_published "$FGPLAY_REPO" main)"
MAIN="$(snapshot "$FGPLAY_REPO" "$TREE" "$MAIN_PARENT" "$MESSAGE

Snapshot of local ${SOURCE_SHA:0:12}.")"
echo "main: published ${MAIN:0:8} (parent ${MAIN_PARENT:0:8})"

if [[ "$DRY" == 1 ]]; then echo "Dry run: nothing pushed."; exit 0; fi
# On an empty repository GitHub makes the first branch it receives the
# default one (and reads the languages from it), so main goes first there.
if [[ -z "$MAIN_PARENT" ]]; then
  git push -q "$REMOTE" "$MAIN:refs/heads/main"
fi
for entry in "${ENGINES[@]}"; do
  path="${entry%%:*}" branch="${entry#*:}"
  key="PUBLISHED_$(published_key "$path")"
  git -C "$FGPLAY_REPO/$path" push -q "$REMOTE" "${!key}:refs/heads/$branch"
  git -C "$FGPLAY_REPO/$path" update-ref "refs/publish/$branch" "${!key}"
done
[[ -z "$MAIN_PARENT" ]] || git push -q "$REMOTE" "$MAIN:refs/heads/main"
git update-ref refs/publish/main "$MAIN"
echo "Published $SOURCE (${SOURCE_SHA:0:12}) to $REMOTE"
