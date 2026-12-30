#!/usr/bin/env bash
# Prints the first Jenkins password. Run in Azure Cloud Shell: bash infra/jenkins-password.sh
set -euo pipefail
RG=${RG:-rg-campus-library}
VM=$(az vm list -g "$RG" --query "[?provisioningState=='Succeeded'].name | [0]" -o tsv)
az vm run-command invoke -g "$RG" -n "$VM" --command-id RunShellScript --query "value[0].message" -o tsv \
  --scripts "docker exec jenkins cat /var/jenkins_home/secrets/initialAdminPassword || tail -n 15 /var/log/cloud-init-output.log"
