#!/usr/bin/env bash
# Publish wiki/*.md from this repository to the GitHub Wiki remote (gpu4ai/proxy-assets.wiki.git).
#
# Prerequisite (one-time GitHub platform limitation):
#   GitHub only initializes *.wiki.git after the very first page is saved once in the Web UI:
#   https://github.com/gpu4ai/proxy-assets/wiki -> "Create the first page" -> "Save page"

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WIKI_SRC="${REPO_DIR}/wiki"
WIKI_REMOTE="${WIKI_REMOTE:-git@github.com:gpu4ai/proxy-assets.wiki.git}"

[[ -d "${WIKI_SRC}" ]] || { echo "ERROR: wiki source dir not found: ${WIKI_SRC}" >&2; exit 1; }

# Enforce public repo hygiene before publishing
if [[ -x "${REPO_DIR}/tests/test-install.sh" ]]; then
    bash "${REPO_DIR}/tests/test-install.sh" >/dev/null
fi
if [[ -x "${REPO_DIR}/tests/test-cnvps.sh" ]]; then
    bash "${REPO_DIR}/tests/test-cnvps.sh" >/dev/null
fi

TMP_WIKI="$(mktemp -d)"
trap 'rm -rf "${TMP_WIKI}"' EXIT

if ! git clone --quiet "${WIKI_REMOTE}" "${TMP_WIKI}/wiki" 2>/dev/null; then
    cat >&2 << EOF
ERROR: Could not clone ${WIKI_REMOTE}.
GitHub does not initialize the .wiki.git repository until the first Wiki page is created once in the Web UI:
  1. Open https://github.com/gpu4ai/proxy-assets/wiki
  2. Click "Create the first page" -> "Save page"
  3. Re-run: ./scripts/publish-wiki.sh
EOF
    exit 1
fi

# Sync markdown pages (remove stale managed pages while preserving .git)
find "${TMP_WIKI}/wiki" -maxdepth 1 -type f -name '*.md' -delete
cp -f "${WIKI_SRC}/"*.md "${TMP_WIKI}/wiki/"

cd "${TMP_WIKI}/wiki"
if [[ -z "$(git status --porcelain)" ]]; then
    echo "GitHub Wiki is already up to date."
    exit 0
fi

git add -A
git commit -m "docs(wiki): sync wiki pages from main@$(git -C "${REPO_DIR}" rev-parse --short HEAD 2>/dev/null || echo local)"
git push origin HEAD
echo "Published $(ls -1 "${WIKI_SRC}/"*.md | wc -l | tr -d ' ') pages to ${WIKI_REMOTE}"
