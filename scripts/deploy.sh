#!/usr/bin/env bash
# Point the Azure web app at an image on Docker Hub, then verify it.
# Both pipelines call this script, so they deploy in exactly the same way.
# Usage: scripts/deploy.sh <dockerhub-user/image> <tag>     (needs a signed-in az)
set -euo pipefail

image=$1
tag=$2
: "${AZURE_RESOURCE_GROUP:?}" "${AZURE_WEBAPP_NAME:?}"
target=(--resource-group "$AZURE_RESOURCE_GROUP" --name "$AZURE_WEBAPP_NAME")

echo "Running before this deploy: $(az webapp config show "${target[@]}" --query linuxFxVersion -o tsv)"
az webapp config container set "${target[@]}" --container-image-name "$image:$tag" --output none
az webapp restart "${target[@]}"

# Jenkins verifies in a stage of its own.
if [[ -n ${SKIP_VERIFY:-} ]]; then exit 0; fi

host=$(az webapp show "${target[@]}" --query defaultHostName -o tsv)
"$(dirname "$0")/verify.sh" "https://$host" "$tag"
