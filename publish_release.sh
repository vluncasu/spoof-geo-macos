#!/bin/bash
set -euo pipefail

# Usage:
#   bash publish_release.sh
# Prompts for GitHub token and publishes SpoofGeo.dmg as a Release asset.

REPO="vluncasu/spoof-geo-macos"
ASSET_FILE="SpoofGeo.dmg"
VERSION_TAG="v3.0.0"
RELEASE_NAME="SpoofGeo v3.0.0"
RELEASE_BODY="Stable build including CDP JS injection, Safari all-tabs geolocation spoofing, app icon integration, and updated documentation."

cd "$(dirname "$0")"

if [[ ! -f "$ASSET_FILE" ]]; then
  echo "ERROR: $ASSET_FILE not found in $(pwd)"
  exit 1
fi

read -s -p "GitHub token (PAT): " GH_TOKEN
echo ""
if [[ -z "${GH_TOKEN}" ]]; then
  echo "ERROR: token is empty"
  exit 1
fi

echo "Creating or reusing release ${VERSION_TAG} on ${REPO}..."

# 1) Try create release
CREATE_RESP=$(curl -s -w "\n%{http_code}" \
  -X POST \
  -H "Authorization: token ${GH_TOKEN}" \
  -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/${REPO}/releases" \
  -d "{\"tag_name\":\"${VERSION_TAG}\",\"name\":\"${RELEASE_NAME}\",\"body\":\"${RELEASE_BODY}\",\"draft\":false,\"prerelease\":false}")

CREATE_BODY=$(echo "$CREATE_RESP" | sed '$d')
CREATE_CODE=$(echo "$CREATE_RESP" | tail -n1)

if [[ "$CREATE_CODE" == "201" ]]; then
  UPLOAD_URL=$(echo "$CREATE_BODY" | sed -n 's/.*"upload_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | sed 's/{?name,label}//')
elif [[ "$CREATE_CODE" == "422" ]]; then
  # Tag already exists -> fetch existing release by tag
  GET_RESP=$(curl -s -w "\n%{http_code}" \
    -H "Authorization: token ${GH_TOKEN}" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/${REPO}/releases/tags/${VERSION_TAG}")
  GET_BODY=$(echo "$GET_RESP" | sed '$d')
  GET_CODE=$(echo "$GET_RESP" | tail -n1)
  if [[ "$GET_CODE" != "200" ]]; then
    echo "ERROR: release exists conflict but could not fetch by tag (HTTP ${GET_CODE})"
    echo "$GET_BODY"
    exit 1
  fi
  UPLOAD_URL=$(echo "$GET_BODY" | sed -n 's/.*"upload_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | sed 's/{?name,label}//')
else
  echo "ERROR: failed to create release (HTTP ${CREATE_CODE})"
  echo "$CREATE_BODY"
  exit 1
fi

if [[ -z "$UPLOAD_URL" ]]; then
  echo "ERROR: failed to parse upload_url"
  exit 1
fi

# 2) If asset already exists, delete it first
REL_INFO=$(curl -s \
  -H "Authorization: token ${GH_TOKEN}" \
  -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/${REPO}/releases/tags/${VERSION_TAG}")
ASSET_ID=$(echo "$REL_INFO" | sed -n 's/.*"id"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*,[[:space:]]*"node_id".*/\1/p' | head -n1)

# Parse asset id for matching name (best-effort with awk)
MATCHING_ASSET_ID=$(echo "$REL_INFO" | awk -v name="$ASSET_FILE" '
  BEGIN{RS="\{";FS="\n"}
  $0 ~ "\"name\"[[:space:]]*:[[:space:]]*\""name"\"" {
    for(i=1;i<=NF;i++){
      if($i ~ /"id"[[:space:]]*:[[:space:]]*[0-9]+/){
        gsub(/[^0-9]/,"",$i); print $i; exit
      }
    }
  }
')

if [[ -n "${MATCHING_ASSET_ID}" ]]; then
  echo "Asset ${ASSET_FILE} already exists. Deleting old asset ${MATCHING_ASSET_ID}..."
  curl -s -o /dev/null -w "%{http_code}" \
    -X DELETE \
    -H "Authorization: token ${GH_TOKEN}" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/${REPO}/releases/assets/${MATCHING_ASSET_ID}" >/dev/null
fi

# 3) Upload DMG asset
echo "Uploading ${ASSET_FILE}..."
UPLOAD_CODE=$(curl -s -o /tmp/release_upload_resp.json -w "%{http_code}" \
  -X POST \
  -H "Authorization: token ${GH_TOKEN}" \
  -H "Content-Type: application/octet-stream" \
  --data-binary "@${ASSET_FILE}" \
  "${UPLOAD_URL}?name=${ASSET_FILE}")

if [[ "$UPLOAD_CODE" != "201" ]]; then
  echo "ERROR: upload failed (HTTP ${UPLOAD_CODE})"
  cat /tmp/release_upload_resp.json
  rm -f /tmp/release_upload_resp.json
  exit 1
fi

rm -f /tmp/release_upload_resp.json

echo "Done. Release URL: https://github.com/${REPO}/releases/tag/${VERSION_TAG}"
