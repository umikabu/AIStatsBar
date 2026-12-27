#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

REMOTE="public"
BRANCH="main"
REF="HEAD"
TAG_NAME=""
NO_TAG=0
COMMIT_MSG=""
INIT=0
SKIP_CHECKS=0
DRY_RUN=0

require_arg() {
    local flag="$1"
    local argc="$2"
    if [[ "${argc}" -lt 2 ]]; then
        echo "Error: ${flag} requires a value." >&2
        exit 1
    fi
}

usage() {
    cat <<USAGE
Usage: $0 [options]

Publishes a single squashed snapshot commit from a private dev ref to the public release remote
without exposing private development commit history.

Options:
  --remote <name>     Target public remote name (default: public; 'origin' is forbidden)
  --branch <name>     Target public branch name (default: main)
  --ref <git-ref>     Source git ref to snapshot (default: HEAD)
  --tag <tag>         Release tag to create on the public commit (default: v<VERSION> from ref)
  --no-tag            Publish snapshot commit without creating or pushing a release tag
  --message <msg>     Commit message (default: 'release: <tag>' or 'chore(release): publish public snapshot')
  --init              Create an orphan root commit and force-push branch/tag (initial reset only)
  --skip-checks       Skip validate-catalog.py verification
  --dry-run           Validate inputs and print planned operations without creating objects or pushing
  -h, --help          Show this help message
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --remote)
            require_arg "$1" "$#"
            REMOTE="$2"
            shift 2
            ;;
        --branch)
            require_arg "$1" "$#"
            BRANCH="$2"
            shift 2
            ;;
        --ref)
            require_arg "$1" "$#"
            REF="$2"
            shift 2
            ;;
        --tag)
            require_arg "$1" "$#"
            TAG_NAME="$2"
            shift 2
            ;;
        --no-tag)
            NO_TAG=1
            shift
            ;;
        --message)
            require_arg "$1" "$#"
            COMMIT_MSG="$2"
            shift 2
            ;;
        --init)
            INIT=1
            shift
            ;;
        --skip-checks)
            SKIP_CHECKS=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: Unknown argument '$1'" >&2
            exit 1
            ;;
    esac
done

if [[ "${REMOTE}" == "origin" ]]; then
    echo "Error: Refusing to publish to 'origin' (reserved for the private dev repo)." >&2
    exit 1
fi

if [[ "${NO_TAG}" == "1" && -n "${TAG_NAME}" ]]; then
    echo "Error: --tag and --no-tag cannot be used together." >&2
    exit 1
fi

cd "${PROJECT_ROOT}"

if ! git remote get-url "${REMOTE}" >/dev/null 2>&1; then
    echo "Error: Remote '${REMOTE}' is not configured." >&2
    exit 1
fi

if [[ "${REF}" == "HEAD" ]]; then
    if ! git diff --quiet || ! git diff --cached --quiet; then
        echo "Error: Working tree has uncommitted tracked changes. Commit or stash them before publishing." >&2
        exit 1
    fi
fi

if [[ "${SKIP_CHECKS}" == "0" && "${REF}" == "HEAD" ]]; then
    echo "Validating parametric catalog..."
    python3 "${SCRIPT_DIR}/validate-catalog.py"
fi

TREE_SHA="$(git rev-parse --verify "${REF}^{tree}")"

if [[ "${NO_TAG}" == "0" ]]; then
    REF_VERSION="$(git show "${REF}:VERSION" | tr -d '[:space:]')"
    if [[ -z "${REF_VERSION}" ]]; then
        echo "Error: VERSION file in '${REF}' is empty." >&2
        exit 1
    fi
    if [[ -z "${TAG_NAME}" ]]; then
        TAG_NAME="v${REF_VERSION}"
    fi
    if [[ "${TAG_NAME}" != "v${REF_VERSION}" ]]; then
        echo "Error: Tag '${TAG_NAME}' does not match VERSION '${REF_VERSION}' in '${REF}'." >&2
        exit 1
    fi
fi

if [[ -z "${COMMIT_MSG}" ]]; then
    if [[ "${NO_TAG}" == "0" ]]; then
        COMMIT_MSG="release: ${TAG_NAME}"
    else
        COMMIT_MSG="chore(release): publish public snapshot"
    fi
fi

PARENT_SHA=""
if [[ "${INIT}" == "0" ]]; then
    echo "Fetching ${REMOTE}/${BRANCH}..."
    git fetch --no-tags "${REMOTE}" "${BRANCH}"
    PARENT_SHA="$(git rev-parse --verify "refs/remotes/${REMOTE}/${BRANCH}")"
    PARENT_TREE="$(git rev-parse --verify "${PARENT_SHA}^{tree}")"
    if [[ "${TREE_SHA}" == "${PARENT_TREE}" ]]; then
        echo "Public branch ${REMOTE}/${BRANCH} already matches target tree ${TREE_SHA}; nothing to publish."
        exit 0
    fi
fi

MODE_DESC="fast-forward (parent: ${PARENT_SHA})"
if [[ "${INIT}" == "1" ]]; then
    MODE_DESC="init/orphan (force-push)"
fi

if [[ "${DRY_RUN}" == "1" ]]; then
    echo "[DRY RUN] Remote:   ${REMOTE} ($(git remote get-url "${REMOTE}"))"
    echo "[DRY RUN] Branch:   ${BRANCH}"
    echo "[DRY RUN] Source:   ${REF} (tree: ${TREE_SHA})"
    echo "[DRY RUN] Mode:     ${MODE_DESC}"
    echo "[DRY RUN] Message:  ${COMMIT_MSG}"
    if [[ "${NO_TAG}" == "0" ]]; then
        echo "[DRY RUN] Tag:      ${TAG_NAME}"
    else
        echo "[DRY RUN] Tag:      (none)"
    fi
    exit 0
fi

if [[ "${INIT}" == "1" ]]; then
    PUB_COMMIT="$(git commit-tree "${TREE_SHA}" -m "${COMMIT_MSG}")"
else
    PUB_COMMIT="$(git commit-tree "${TREE_SHA}" -p "${PARENT_SHA}" -m "${COMMIT_MSG}")"
fi

TAG_OBJ=""
if [[ "${NO_TAG}" == "0" ]]; then
    TAGGER_IDENT="$(git var GIT_COMMITTER_IDENT)"
    TAG_OBJ="$(printf 'object %s\ntype commit\ntag %s\ntagger %s\n\nAIStatsBar %s\n' \
        "${PUB_COMMIT}" "${TAG_NAME}" "${TAGGER_IDENT}" "${TAG_NAME}" | git mktag)"
fi

if [[ "${INIT}" == "1" ]]; then
    git -c http.postBuffer=52428800 push --force "${REMOTE}" "${PUB_COMMIT}:refs/heads/${BRANCH}"
    if [[ "${NO_TAG}" == "0" ]]; then
        git push --force "${REMOTE}" "${TAG_OBJ}:refs/tags/${TAG_NAME}"
    fi
else
    git -c http.postBuffer=52428800 push "${REMOTE}" "${PUB_COMMIT}:refs/heads/${BRANCH}"
    if [[ "${NO_TAG}" == "0" ]]; then
        git push "${REMOTE}" "${TAG_OBJ}:refs/tags/${TAG_NAME}"
    fi
fi

git fetch --no-tags "${REMOTE}" "${BRANCH}"

echo "Published public commit: ${PUB_COMMIT} -> ${REMOTE}/${BRANCH}"
if [[ "${NO_TAG}" == "0" ]]; then
    echo "Published public tag:    ${TAG_NAME} (${TAG_OBJ})"
fi
