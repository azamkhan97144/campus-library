#!/usr/bin/env bash
# Sets up the pipeline on the Jenkins VM, so nothing has to be clicked in Jenkins.
# Run in Azure Cloud Shell: bash infra/jenkins-job.sh
set -euo pipefail
cd "$(dirname "$0")/.."
RG=${RG:-rg-campus-library}
REPO=azamkhan9714/campus-library

# Asks Docker Hub whether the key works and may publish. The key goes in through stdin, so it never shows in the process list.
check_key() {
  local reply
  reply=$(curl -s -m 20 -K - "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$REPO:pull,push" <<<"user = \"${REPO%%/*}:$1\"") || return 3
  python3 -c '
import base64, json, sys
try:
    reply = json.load(sys.stdin)
except ValueError:
    sys.exit(3)
if "token" not in reply:
    sys.exit(1)
part = reply["token"].split(".")[1]
access = json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4))).get("access", [])
sys.exit(0 if any("push" in item["actions"] for item in access) else 2)' <<<"$reply"
}

# The key that "docker login" saved on this computer, if there is one.
saved_key() {
  python3 -c '
import base64, json, os
try:
    with open(os.path.expanduser("~/.docker/config.json")) as file:
        auth = json.load(file)["auths"]["https://index.docker.io/v1/"]["auth"]
    print(base64.b64decode(auth).decode().partition(":")[2])
except (OSError, ValueError, KeyError):
    pass'
}

token=$(saved_key)
if [[ $token =~ ^[A-Za-z0-9_-]{20,}$ ]] && check_key "$token"; then
  echo "KEY OK: using the key from your docker login"
else
  token=
fi

while [[ -z $token ]]; do
  read -rsp "Paste your Docker Hub key (nothing will be shown), then press Enter: " token || exit 1
  echo
  token=${token//[[:space:]]/}
  if ! [[ $token =~ ^[A-Za-z0-9_-]{20,}$ ]]; then
    echo "That is not a key (${#token} characters). It starts with dckr_pat_. Copy it again."
    token=
    continue
  fi
  result=0
  check_key "$token" || result=$?
  case $result in
    0) echo "KEY OK"; break ;;
    1) echo "WRONG KEY: Docker Hub refused it (${#token} characters pasted). Copy the whole key again, or make a new one." ;;
    2) echo "READ-ONLY KEY: make a new key with Read & Write access." ;;
    *) echo "Could not reach Docker Hub. Try again." ;;
  esac
  token=
done

script=infra/jenkins-job.generated.sh
trap 'rm -f "$script"' EXIT
(umask 077; { printf "DOCKERHUB_TOKEN='%s' bash -s <<'CONFIGURE'\n" "$token"; cat jenkins/configure.sh; echo CONFIGURE; } > "$script")
VM=$(az vm list -g "$RG" --query "[?provisioningState=='Succeeded'].name | [0]" -o tsv)
echo "Setting up Jenkins on $VM (1 to 3 minutes)"
az vm run-command invoke -g "$RG" -n "$VM" --command-id RunShellScript --scripts "@$script" --query "value[0].message" -o tsv
