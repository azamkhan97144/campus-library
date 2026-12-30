#!/usr/bin/env bash
# Wait until the site is healthy AND serves the expected commit.
# Usage: scripts/verify.sh https://my-app.azurewebsites.net <image tag or short sha>
set -euo pipefail

url=${1%/}
commit=${2##*-}   # gha-abc1234 and jenkins-abc1234 are the same commit
attempts=${ATTEMPTS:-40}
delay=${DELAY:-15}

for ((i = 1; i <= attempts; i++)); do
  health=$(curl -s -o /dev/null -m 20 -w '%{http_code}' "$url/health" || true)
  version=$(curl -sf -m 20 "$url/version" || true)
  echo "[$i/$attempts] health=$health version=${version:-none}"
  if [[ $health == 200 && $version == *"$commit\""* ]]; then
    echo "Verified: $url is serving commit $commit"
    exit 0
  fi
  if ((i < attempts)); then sleep "$delay"; fi
done

echo "FAILED: $url did not serve commit $commit in time" >&2
exit 1
