#!/usr/bin/env bash
# Creates everything this project needs in Azure. Safe to run again if a step fails.
# Run it in Azure Cloud Shell (Bash) from the repository folder:
#
#   bash infra/azure-setup.sh
#
# It asks for your Docker Hub username and MY_IP, unless you set them as variables first.
# MY_IP is your own public IP (search "what is my ip" on your computer). Only that address
# and GitHub's webhook servers can reach Jenkins. Optional: GITHUB_REPO, LOCATION, VM_SIZE.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -z ${GITHUB_REPO:-} ]]; then
  GITHUB_REPO=$(git remote get-url origin | sed -E 's#.*github\.com[:/]##; s#\.git$##')
fi
[[ -n ${DOCKERHUB_USERNAME:-} ]] || read -rp "Docker Hub username: " DOCKERHUB_USERNAME
[[ -n ${MY_IP:-} ]] || read -rp "Your public IP address: " MY_IP
[[ $DOCKERHUB_USERNAME =~ ^[a-z0-9_-]+$ ]] || { echo "Enter your Docker Hub username in small letters" >&2; exit 1; }
[[ $MY_IP =~ ^[0-9]+(\.[0-9]+){3}$ ]] || { echo "MY_IP must be an IPv4 address like 203.0.113.7" >&2; exit 1; }

RG=${RG:-rg-campus-library}
VM=vm-jenkins
VM_SIZE=${VM_SIZE:-Standard_B2s}
SUB=$(az account show --query id -o tsv)
TENANT=$(az account show --query tenantId -o tsv)
suffix=$(printf %s "$SUB$GITHUB_REPO" | sha256sum | cut -c1-6)   # globally unique, same on every run
APP=campus-library-$suffix
step() { printf '\n==> %s\n' "$*"; }

if [[ -z ${LOCATION:-} ]]; then
  # Student subscriptions may only use a few regions. Read the first allowed one from the policy.
  LOCATION=$({ az policy assignment list -o json 2>/dev/null || echo '[]'; } | jq -r '
    [.[] | .parameters // {} | to_entries[] | select(.key | test("allowedLocations"; "i")) | .value.value[]?][0] // "eastus"')
fi
echo "Subscription $SUB, region $LOCATION, web app $APP"

step "Registering resource providers (a few minutes on a new subscription)"
for provider in Web Compute Network ManagedIdentity Insights; do
  az provider register --namespace "Microsoft.$provider" --wait &
done
wait

step "Resource group"
az group create -n "$RG" -l "$LOCATION" -o none
RG_ID=$(az group show -n "$RG" --query id -o tsv)

step "App Service (B1 Linux plan and container web app)"
az appservice plan create -g "$RG" -n plan-campus-library --is-linux --sku B1 -l "$LOCATION" -o none
if ! az webapp show -g "$RG" -n "$APP" -o none 2>/dev/null; then
  az webapp create -g "$RG" -p plan-campus-library -n "$APP" --https-only true \
    --container-image-name mcr.microsoft.com/appsvc/staticsite:latest -o none
fi
az webapp config appsettings set -g "$RG" -n "$APP" -o none --settings \
  WEBSITES_PORT=8000 APP_ENV=production SEED_DEMO_DATA=true \
  DOCKER_REGISTRY_SERVER_URL=https://index.docker.io SECRET_KEY="$(openssl rand -hex 32)"
az webapp config set -g "$RG" -n "$APP" --always-on true \
  --generic-configurations '{"healthCheckPath": "/health"}' -o none
az webapp log config -g "$RG" -n "$APP" --docker-container-logging filesystem -o none

step "GitHub Actions identity (OIDC, no password)"
az identity create -g "$RG" -n id-github-actions -l "$LOCATION" -o none
CLIENT_ID=$(az identity show -g "$RG" -n id-github-actions --query clientId -o tsv)
PRINCIPAL_ID=$(az identity show -g "$RG" -n id-github-actions --query principalId -o tsv)
az role assignment create --assignee-object-id "$PRINCIPAL_ID" --assignee-principal-type ServicePrincipal \
  --role "Website Contributor" --scope "$RG_ID" -o none
# Repositories created since mid-2026 put numeric IDs in the OIDC subject; older ones do not. Trust both forms.
repo_json=$(curl -fsS "https://api.github.com/repos/$GITHUB_REPO") ||
  { echo "Cannot read $GITHUB_REPO on GitHub. Is it public and spelled correctly?" >&2; exit 1; }
subject_ids=$(jq -r '"\(.owner.login)@\(.owner.id)/\(.name)@\(.id)"' <<<"$repo_json")
subject_names=$(jq -r .full_name <<<"$repo_json")
trust() {
  az identity federated-credential create -g "$RG" --identity-name id-github-actions -n "$1" -o none \
    --issuer https://token.actions.githubusercontent.com --audiences api://AzureADTokenExchange \
    --subject "repo:$2:environment:production"
}
trust github-ids "$subject_ids"
trust github-names "$subject_names"

step "Jenkins VM ($VM_SIZE)"
if ! az vm show -g "$RG" -n "$VM" -o none 2>/dev/null; then
  cat > infra/jenkins-vm.generated.sh <<VMSCRIPT
#!/bin/bash
set -eux
apt-get update
apt-get install -y docker.io docker-buildx
mkdir -p /opt/jenkins
echo $(base64 -w0 jenkins/Dockerfile) | base64 -d > /opt/jenkins/Dockerfile
docker build -t campus-jenkins /opt/jenkins
docker run -d --name jenkins --restart unless-stopped -p 8080:8080 \\
  -v jenkins_home:/var/jenkins_home -v /var/run/docker.sock:/var/run/docker.sock \\
  --group-add "\$(getent group docker | cut -d: -f3)" \\
  -e AZURE_RESOURCE_GROUP='$RG' -e AZURE_WEBAPP_NAME='$APP' -e DOCKERHUB_USERNAME='$DOCKERHUB_USERNAME' \\
  campus-jenkins
VMSCRIPT
  # The VM signs in to Azure with its own managed identity, limited to web apps in this group.
  az vm create -g "$RG" -n "$VM" -l "$LOCATION" --image Canonical:ubuntu-24_04-lts:server:latest --size "$VM_SIZE" \
    --admin-username azureuser --generate-ssh-keys --public-ip-sku Standard \
    --public-ip-address-dns-name "jenkins-$suffix" --nsg nsg-jenkins --nsg-rule NONE \
    --assign-identity '[system]' --role "Website Contributor" --scope "$RG_ID" \
    --custom-data infra/jenkins-vm.generated.sh -o none
fi
mapfile -t hooks < <(curl -fsS https://api.github.com/meta | jq -r '.hooks[] | select(contains(":") | not)')
az network nsg rule create -g "$RG" --nsg-name nsg-jenkins -n allow-jenkins --priority 100 \
  --access Allow --protocol Tcp --destination-port-ranges 8080 \
  --source-address-prefixes "$MY_IP/32" "${hooks[@]}" -o none

step "Azure Monitor alert when the health check fails"
az monitor metrics alert create -g "$RG" -n alert-app-unhealthy --scopes "$RG_ID/providers/Microsoft.Web/sites/$APP" \
  --condition "avg HealthCheckStatus < 100" --window-size 5m --evaluation-frequency 1m --severity 1 \
  --description "The /health endpoint is failing" -o none ||
  echo "WARNING: could not create the alert. Everything else is ready; you can add it in the portal."

APP_HOST=$(az webapp show -g "$RG" -n "$APP" --query defaultHostName -o tsv)
VM_HOST=$(az vm show -d -g "$RG" -n "$VM" --query fqdns -o tsv)
cat <<DONE

================ DONE: copy everything below ================
GitHub repository VARIABLES (Settings > Secrets and variables > Actions > Variables).
These are identifiers, not passwords:
  AZURE_CLIENT_ID=$CLIENT_ID
  AZURE_TENANT_ID=$TENANT
  AZURE_SUBSCRIPTION_ID=$SUB
  AZURE_RESOURCE_GROUP=$RG
  AZURE_WEBAPP_NAME=$APP
  DOCKERHUB_USERNAME=$DOCKERHUB_USERNAME

Application:     https://$APP_HOST
Jenkins:         http://$VM_HOST:8080   (ready about 10 minutes after the VM is created)
GitHub webhook:  http://$VM_HOST:8080/github-webhook/

First Jenkins password (keep this one private):
  az vm run-command invoke -g $RG -n $VM --command-id RunShellScript --query "value[0].message" -o tsv \\
    --scripts "docker exec jenkins cat /var/jenkins_home/secrets/initialAdminPassword"

When the project has been graded, stop all charges with:
  az group delete -n $RG
DONE
