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
trap 'echo "Stopped."; exit 130' INT   # Ctrl+C stops the whole script, not just one step
cd "$(dirname "$0")/.."

if [[ -z ${GITHUB_REPO:-} ]]; then
  GITHUB_REPO=$(git remote get-url origin | sed -E 's#.*github\.com[:/]##; s#\.git$##')
fi
answers=infra/answers.generated.env   # remembered for the next run, ignored by Git
# shellcheck disable=SC1090
if [[ -z ${DOCKERHUB_USERNAME:-}${MY_IP:-} && -f $answers ]]; then source "$answers"; fi
[[ -n ${DOCKERHUB_USERNAME:-} ]] || read -rp "Docker Hub username: " DOCKERHUB_USERNAME
[[ -n ${MY_IP:-} ]] || read -rp "Your public IP address: " MY_IP
[[ $DOCKERHUB_USERNAME =~ ^[a-z0-9_-]+$ ]] || { echo "Enter your Docker Hub username in small letters" >&2; exit 1; }
[[ $MY_IP =~ ^[0-9]+(\.[0-9]+){3}$ ]] || { echo "MY_IP must be an IPv4 address like 203.0.113.7" >&2; exit 1; }

printf 'DOCKERHUB_USERNAME=%s\nMY_IP=%s\n' "$DOCKERHUB_USERNAME" "$MY_IP" > "$answers"

RG=${RG:-rg-campus-library}
SUB=$(az account show --query id -o tsv)
TENANT=$(az account show --query tenantId -o tsv)
suffix=$(printf %s "$SUB$GITHUB_REPO" | sha256sum | cut -c1-6)   # globally unique, same on every run
APP=campus-library-$suffix
step() { printf '\n==> %s\n' "$*"; }

# Many subscriptions have no quota in some regions, so build a list and use the first that works:
# LOCATION if set, else the regions a student policy allows, else regions already in use plus common ones.
if [[ -n ${LOCATION:-} ]]; then
  regions=("$LOCATION")
else
  mapfile -t regions < <({ az policy assignment list -o json 2>/dev/null || echo '[]'; } | jq -r '
    [.[] | .parameters // {} | to_entries[] | select(.key | test("allowedLocations"; "i")) | .value.value[]?] | unique[]')
  if ((${#regions[@]} == 0)); then
    mapfile -t regions < <({
      az appservice plan list --query "[].location" -o tsv | tr -d ' ' | tr '[:upper:]' '[:lower:]'
      printf '%s\n' centralus westus2 westus3 canadacentral northeurope westeurope uksouth swedencentral \
        francecentral centralindia southeastasia uaenorth australiaeast eastus eastus2
    } | awk '!seen[$0]++')
  fi
fi
errors=infra/last-error.generated.log
echo "Subscription $SUB, web app $APP"

step "Registering resource providers (a few minutes on a new subscription)"
for provider in Web Compute Network ManagedIdentity Insights; do
  az provider register --namespace "Microsoft.$provider" --wait &
done
wait

step "Resource group"
[[ $(az group exists -n "$RG") == true ]] || az group create -n "$RG" -l "${regions[0]}" -o none
RG_ID=$(az group show -n "$RG" --query id -o tsv)
RG_LOCATION=$(az group show -n "$RG" --query location -o tsv)

step "App Service plan"
PLAN=plan-campus-library
create_plan() {
  local sku region
  for sku in B1 F1; do   # F1 is the free tier: slower, but enough for a demo
    for region in "${regions[@]}"; do
      echo "Trying $sku in $region"
      if az appservice plan create -g "$RG" -n "$PLAN" --is-linux --sku "$sku" -l "$region" -o none 2>"$errors"; then
        echo "Created the $sku plan in $region"
        return
      fi
    done
  done
  cat "$errors" >&2
  echo "ERROR: no region accepted the App Service plan. The last reason is above." >&2
  return 1
}
if [[ -z $(az appservice plan list -g "$RG" --query "[?name=='$PLAN'].name" -o tsv) ]]; then create_plan; fi

step "Web app"
if [[ -z $(az webapp list -g "$RG" --query "[?name=='$APP'].name" -o tsv) ]]; then
  az webapp create -g "$RG" -p "$PLAN" -n "$APP" --https-only true \
    --container-image-name mcr.microsoft.com/appsvc/staticsite:latest -o none
fi
az webapp config appsettings set -g "$RG" -n "$APP" -o none --settings \
  WEBSITES_PORT=8000 APP_ENV=production SEED_DEMO_DATA=true \
  DOCKER_REGISTRY_SERVER_URL=https://index.docker.io SECRET_KEY="$(openssl rand -hex 32)"
az webapp config set -g "$RG" -n "$APP" --always-on true -o none 2>"$errors" || echo "Always On is not available on this plan"
az webapp config set -g "$RG" -n "$APP" \
  --generic-configurations '{"healthCheckPath": "/health"}' -o none
az webapp log config -g "$RG" -n "$APP" --docker-container-logging filesystem -o none

step "GitHub Actions identity (OIDC, no password)"
az identity create -g "$RG" -n id-github-actions -l "$RG_LOCATION" -o none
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

github_values() {
  cat <<VALUES
GitHub repository VARIABLES (Settings > Secrets and variables > Actions > Variables).
These are identifiers, not passwords:
  AZURE_CLIENT_ID=$CLIENT_ID
  AZURE_TENANT_ID=$TENANT
  AZURE_SUBSCRIPTION_ID=$SUB
  AZURE_RESOURCE_GROUP=$RG
  AZURE_WEBAPP_NAME=$APP
  DOCKERHUB_USERNAME=$DOCKERHUB_USERNAME
VALUES
}
step "GitHub Actions can deploy now. You can enter these while the VM is created."
github_values

# Refused attempts leave unused network parts behind, and unused public addresses cost money.
remove_leftovers() {
  local nic name
  for nic in $(az network nic list -g "$RG" --query "[?virtualMachine==null && starts_with(name, 'nic-vm-jenkins-')].name" -o tsv); do
    name=${nic#nic-}
    echo "Removing unused network parts of $name"
    az network nic delete -g "$RG" -n "$nic" -o none || continue
    az network public-ip delete -g "$RG" -n "ip-$name" -o none || true
    az network vnet delete -g "$RG" -n "vnet-$name" -o none || true
    az network nsg delete -g "$RG" -n "nsg-$name" -o none || true
  done
}

step "Jenkins VM"
VM=$(az vm list -g "$RG" --query "[?provisioningState=='Succeeded'].name | [0]" -o tsv)
if [[ -z $VM ]]; then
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
  [[ -f ~/.ssh/id_rsa.pub ]] || ssh-keygen -q -t rsa -b 4096 -N '' -f ~/.ssh/id_rsa
  # Built from single steps, because "az vm create" can hide the reason when Azure refuses a request.
  start_vm() {
    local size=$1 region=$2 nic state
    VM=vm-jenkins-$region
    az network nsg create -g "$RG" -n "nsg-$VM" -l "$region" -o none || return 1
    az network vnet create -g "$RG" -n "vnet-$VM" -l "$region" --subnet-name default -o none || return 1
    az network public-ip create -g "$RG" -n "ip-$VM" -l "$region" --sku Standard --dns-name "jenkins-$suffix" -o none || return 1
    az network nic create -g "$RG" -n "nic-$VM" -l "$region" --vnet-name "vnet-$VM" --subnet default \
      --public-ip-address "ip-$VM" --network-security-group "nsg-$VM" -o none || return 1
    nic=$(az network nic show -g "$RG" -n "nic-$VM" --query id -o tsv) || return 1
    jq -n --arg region "$region" --arg size "$size" --arg nic "$nic" --arg key "$(cat ~/.ssh/id_rsa.pub)" \
      --arg script "$(base64 -w0 infra/jenkins-vm.generated.sh)" '{
        location: $region, identity: {type: "SystemAssigned"},
        properties: {
          hardwareProfile: {vmSize: $size},
          storageProfile: {
            imageReference: {publisher: "Canonical", offer: "ubuntu-24_04-lts", sku: "server", version: "latest"},
            osDisk: {createOption: "FromImage", deleteOption: "Delete", managedDisk: {storageAccountType: "StandardSSD_LRS"}}},
          osProfile: {
            computerName: "jenkins", adminUsername: "azureuser", customData: $script,
            linuxConfiguration: {disablePasswordAuthentication: true,
              ssh: {publicKeys: [{path: "/home/azureuser/.ssh/authorized_keys", keyData: $key}]}}},
          networkProfile: {networkInterfaces: [{id: $nic}]}}}' > infra/vm.generated.json
    az rest --method put --body @infra/vm.generated.json -o none \
      --url "https://management.azure.com$RG_ID/providers/Microsoft.Compute/virtualMachines/$VM?api-version=2024-07-01" || return 1
    for _ in {1..40}; do
      state=$(az vm show -g "$RG" -n "$VM" --query provisioningState -o tsv) || return 1
      case $state in
        Succeeded) return 0 ;;
        Failed) az vm get-instance-view -g "$RG" -n "$VM" --query "instanceView.statuses[].message" -o tsv >&2; return 1 ;;
      esac
      sleep 8
    done
    echo "The VM did not start in time (state: $state)" >&2
    return 1
  }
  # List the 2-CPU x64 sizes with 4 to 16 GB that this subscription may use AND has unused quota for.
  find_sizes() {
    az vm list-skus --resource-type virtualMachines -o json > infra/skus.generated.json || return 1
    rm -f infra/usage-*.generated.json
    printf '%s\n' "${regions[@]}" | xargs -P 6 -I{} sh -c \
      'az vm list-usage -l {} -o json 2>/dev/null | jq -c "map({r: \"{}\", f: (.name.value | ascii_downcase), free: ((.limit | tonumber) - (.currentValue | tonumber))})" > infra/usage-{}.generated.json' || true
    cat infra/usage-*.generated.json | jq -s 'add // [] | map({key: (.r + "/" + .f), value: .free}) | from_entries' > infra/quota.generated.json
    jq -r --arg want "${VM_SIZE:-}" --slurpfile quota infra/quota.generated.json '
      ["Standard_B2s","Standard_B2als_v2","Standard_B2ls_v2","Standard_B2as_v2","Standard_B2s_v2","Standard_A2_v2",
       "Standard_F2s_v2","Standard_D2as_v4","Standard_D2as_v5","Standard_D2s_v3","Standard_D2s_v4","Standard_D2s_v5"] as $cheap
      | [.[] | select(any(.restrictions[]?; .type == "Location") | not)
          | (.capabilities // [] | map({key: .name, value: .value}) | from_entries) as $c
          | select($c.vCPUs == "2" and ($c.MemoryGB | tonumber) >= 4 and ($c.MemoryGB | tonumber) <= 16
              and ($c.CpuArchitectureType // "x64") == "x64" and (($c.HyperVGenerations // "V1,V2") | contains("V2"))
              and (($c.DiskControllerTypes // "SCSI") | contains("SCSI")))
          | select(.name | test("^Standard_(B|DS?|E|F|A)2[a-z]*(_v[0-9]+)?$"))
          | select($want == "" or .name == $want)
          | .name as $n | (.family | ascii_downcase) as $f | .locations[] | ascii_downcase as $r
          | select(($quota[0][$r + "/" + $f] // 0) >= 2 and ($quota[0][$r + "/cores"] // 0) >= 2)
          | {n: $n, r: $r, rank: ($cheap | index($n) // 99), mem: ($c.MemoryGB | tonumber)}]
      | sort_by(.rank, .mem)[] | "\(.n) \(.r)"' infra/skus.generated.json > infra/sizes.generated.txt
  }
  create_vm() {
    local size region reason tries=0 closed=" "
    echo "Checking which server sizes have room on this subscription (1 to 2 minutes)"
    find_sizes 2>"$errors" || { cat "$errors" >&2; return 1; }
    echo "Found $(wc -l < infra/sizes.generated.txt) size and region pairs with room"
    while read -r size region <&3; do
      [[ $closed != *" $region "* ]] || continue
      if ((++tries > 8)); then break; fi
      echo "Trying $size in $region"
      if start_vm "$size" "$region" 2>"$errors"; then
        echo "Created $size in $region"
        return
      fi
      reason=$(grep -vi '^warning' "$errors" | tr -d '\r' | tr -s '\n ' ' ' || true)
      echo "  refused: ${reason:0:300}"
      if grep -qiE 'RequestDisallowed|locationineligible' "$errors"; then closed+="$region "; fi
    done 3< infra/sizes.generated.txt
    echo "ERROR: this subscription has no room for the Jenkins VM." >&2
    return 1
  }
  create_vm || { remove_leftovers; exit 1; }
fi
remove_leftovers
# The VM signs in to Azure with its own managed identity, limited to web apps in this group.
az role assignment create --assignee-object-id "$(az vm show -g "$RG" -n "$VM" --query identity.principalId -o tsv)" \
  --assignee-principal-type ServicePrincipal --role "Website Contributor" --scope "$RG_ID" -o none
mapfile -t hooks < <(curl -fsS https://api.github.com/meta | jq -r '.hooks[] | select(contains(":") | not)')
az network nsg rule create -g "$RG" --nsg-name "nsg-$VM" -n allow-jenkins --priority 100 \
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
$(github_values)

Application:     https://$APP_HOST
Jenkins:         http://$VM_HOST:8080   (ready about 10 minutes after the VM is created)
GitHub webhook:  http://$VM_HOST:8080/github-webhook/

First Jenkins password (keep this one private):
  bash infra/jenkins-password.sh

When the project has been graded, stop all charges with:
  az group delete -n $RG
DONE
