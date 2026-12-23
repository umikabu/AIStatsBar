#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CATALOG_REL="Sources/AIStatsBarCore/Resources/catalog.json"

MODE="catalog-only"
DRY_RUN=0
SKIP_PUSH=0
CHECK_URLS=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --mode)
            if [[ $# -lt 2 ]]; then
                echo "Error: --mode requires 'catalog-only' or 'release'." >&2
                exit 1
            fi
            MODE="$2"
            shift 2
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --skip-push)
            SKIP_PUSH=1
            shift
            ;;
        --check-urls)
            CHECK_URLS=1
            shift
            ;;
        -h|--help)
            cat <<USAGE
Usage: $0 [--mode catalog-only|release] [--check-urls] [--skip-push] [--dry-run]

Modes:
  catalog-only (default): Validates catalog.json, runs swift test, commits catalog.json, and pushes to origin main.
                          Active AIStatsBar installs pick up the update automatically via OTA sync.
  release:                Also bumps patch SemVer in VERSION, updates README.md/PROJECT_SPECS.md headers,
                          commits, creates annotated tag v<VERSION>, and pushes to trigger GitHub Releases & Homebrew Cask.
USAGE
            exit 0
            ;;
        *)
            echo "Error: Unknown argument '$1'" >&2
            exit 1
            ;;
    esac
done

if [[ "${MODE}" != "catalog-only" && "${MODE}" != "release" ]]; then
    echo "Error: Invalid --mode '${MODE}'. Must be 'catalog-only' or 'release'." >&2
    exit 1
fi

cd "${PROJECT_ROOT}"

echo "1/4 Validating catalog..."
if [[ "${CHECK_URLS}" == "1" ]]; then
    python3 "${SCRIPT_DIR}/validate-catalog.py" --check-urls
else
    python3 "${SCRIPT_DIR}/validate-catalog.py"
fi

echo "2/4 Running swift test gate..."
swift test

if git diff --quiet -- "${CATALOG_REL}" && git diff --cached --quiet -- "${CATALOG_REL}" && [[ -z "$(git status --porcelain -- "${CATALOG_REL}")" ]]; then
    echo "No changes detected in ${CATALOG_REL}; nothing to publish."
    exit 0
fi

CATALOG_VERSION="$(python3 -c 'import json; print(json.load(open("Sources/AIStatsBarCore/Resources/catalog.json"))["catalogVersion"])')"
CATALOG_NOTES="$(python3 -c 'import json; print(json.load(open("Sources/AIStatsBarCore/Resources/catalog.json")).get("notes", ""))')"

echo "3/4 Preparing ${MODE} publish for catalog v${CATALOG_VERSION}..."

if [[ "${MODE}" == "catalog-only" ]]; then
    COMMIT_MSG="chore(catalog): update parametric catalog to ${CATALOG_VERSION}"
    if [[ "${DRY_RUN}" == "1" ]]; then
        echo "[DRY RUN] Would commit ${CATALOG_REL} with: ${COMMIT_MSG}"
        [[ -n "${CATALOG_NOTES}" ]] && echo "[DRY RUN] Notes: ${CATALOG_NOTES}"
        [[ "${SKIP_PUSH}" == "0" ]] && echo "[DRY RUN] Would run: git push origin main"
        exit 0
    fi

    git add "${CATALOG_REL}"
    if [[ -n "${CATALOG_NOTES}" ]]; then
        git commit -m "${COMMIT_MSG}" -m "${CATALOG_NOTES}"
    else
        git commit -m "${COMMIT_MSG}"
    fi

    if [[ "${SKIP_PUSH}" == "0" ]]; then
        echo "4/4 Pushing main to origin..."
        git push origin main
    else
        echo "4/4 Skipped push (--skip-push)."
    fi
    exit 0
fi

# release mode: bump patch version
CURRENT_VERSION="$(tr -d '[:space:]' < "${PROJECT_ROOT}/VERSION")"
if ! [[ "${CURRENT_VERSION}" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    echo "Error: Cannot auto-bump non-X.Y.Z version '${CURRENT_VERSION}'." >&2
    exit 1
fi
NEXT_VERSION="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((BASH_REMATCH[3] + 1))"
NEXT_TAG="v${NEXT_VERSION}"

if [[ "${DRY_RUN}" == "1" ]]; then
    echo "[DRY RUN] Would bump VERSION ${CURRENT_VERSION} -> ${NEXT_VERSION}"
    echo "[DRY RUN] Would update README.md and PROJECT_SPECS.md headers to ${NEXT_TAG}"
    echo "[DRY RUN] Would commit, create tag ${NEXT_TAG}, and push origin main + ${NEXT_TAG}"
    exit 0
fi

printf '%s\n' "${NEXT_VERSION}" > "${PROJECT_ROOT}/VERSION"
python3 -c '
import pathlib, sys
old_tag, new_tag = sys.argv[1], sys.argv[2]
for name in ["README.md", "PROJECT_SPECS.md"]:
    p = pathlib.Path(name)
    if p.exists():
        text = p.read_text(encoding="utf-8")
        p.write_text(text.replace(old_tag, new_tag, 1), encoding="utf-8")
' "v${CURRENT_VERSION}" "${NEXT_TAG}"

COMMIT_MSG="chore(release): update catalog to ${CATALOG_VERSION} and bump ${NEXT_TAG}"
git add "${CATALOG_REL}" VERSION README.md PROJECT_SPECS.md
if [[ -n "${CATALOG_NOTES}" ]]; then
    git commit -m "${COMMIT_MSG}" -m "${CATALOG_NOTES}"
else
    git commit -m "${COMMIT_MSG}"
fi
git tag -a "${NEXT_TAG}" -m "AIStatsBar ${NEXT_TAG} (catalog ${CATALOG_VERSION})"

if [[ "${SKIP_PUSH}" == "0" ]]; then
    echo "4/4 Pushing main and tag ${NEXT_TAG} to origin..."
    git push origin main
    git push origin "${NEXT_TAG}"
else
    echo "4/4 Skipped push (--skip-push)."
fi
