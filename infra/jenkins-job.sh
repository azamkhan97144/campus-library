#!/usr/bin/env bash
# Sets up the pipeline on the Jenkins VM, so nothing has to be clicked in Jenkins.
# Run in Azure Cloud Shell: bash infra/jenkins-job.sh
set -euo pipefail
cd "$(dirname "$0")/.."
RG=${RG:-rg-campus-library}
read -rsp "Paste your Docker Hub key (nothing will be shown), then press Enter: " token
echo
token=${token//[[:space:]]/}
[[ $token =~ ^[A-Za-z0-9_-]{20,}$ ]] || { echo "That does not look like a Docker Hub key. It starts with dckr_pat_" >&2; exit 1; }

script=infra/jenkins-job.generated.sh
trap 'rm -f "$script"' EXIT
(umask 077; { printf "DOCKERHUB_TOKEN='%s' bash -s <<'CONFIGURE'\n" "$token"; cat jenkins/configure.sh; echo CONFIGURE; } > "$script")
VM=$(az vm list -g "$RG" --query "[?provisioningState=='Succeeded'].name | [0]" -o tsv)
echo "Setting up Jenkins on $VM (1 to 3 minutes)"
az vm run-command invoke -g "$RG" -n "$VM" --command-id RunShellScript --scripts "@$script" --query "value[0].message" -o tsv
