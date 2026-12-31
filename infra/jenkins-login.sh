#!/usr/bin/env bash
# Gives a Jenkins server outside Azure its own sign-in, limited to web apps in this project's group.
# Run in Azure Cloud Shell: bash infra/jenkins-login.sh   Enter the result in Jenkins only. Never commit it.
set -euo pipefail
RG=${RG:-rg-campus-library}
scope=$(az group show -n "$RG" --query id -o tsv)
login=$(az ad sp create-for-rbac --name campus-library-jenkins --role "Website Contributor" --scopes "$scope" -o json --only-show-errors)
echo "Azure tenant ID:            $(jq -r .tenant <<<"$login")"
echo "Jenkins credential username: $(jq -r .appId <<<"$login")"
echo "Jenkins credential password: $(jq -r .password <<<"$login")"
echo "The password is private. Do not share it or show it in a screenshot."
