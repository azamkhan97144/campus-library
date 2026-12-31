#!/usr/bin/env bash
# Runs the Jenkins server in Docker on any machine that has Docker, such as a GitHub Codespace.
# Use it when Jenkins does not run on the Azure VM. Usage: bash jenkins/start.sh
set -euo pipefail
cd "$(dirname "$0")/.."

[[ -n ${AZURE_TENANT_ID:-} ]] || read -rp "Azure tenant ID: " AZURE_TENANT_ID
docker build -t campus-jenkins jenkins
docker rm -f jenkins >/dev/null 2>&1 || true   # settings and history stay in the jenkins_home volume
docker run -d --name jenkins --restart unless-stopped -p 8080:8080 \
  -v jenkins_home:/var/jenkins_home -v /var/run/docker.sock:/var/run/docker.sock \
  --group-add "$(stat -c %g /var/run/docker.sock)" \
  -e JAVA_OPTS=-Djenkins.model.Jenkins.crumbIssuerProxyCompatibility=true \
  -e AZURE_TENANT_ID="$AZURE_TENANT_ID" \
  -e AZURE_RESOURCE_GROUP=rg-campus-library -e AZURE_WEBAPP_NAME=campus-library-ad043e \
  -e DOCKERHUB_USERNAME=azamkhan9714 campus-jenkins

echo "Waiting for Jenkins to start"
for _ in {1..60}; do
  if curl -sf -o /dev/null http://localhost:8080/login; then break; fi
  sleep 3
done
url=http://localhost:8080
if [[ -n ${CODESPACE_NAME:-} ]]; then url=https://$CODESPACE_NAME-8080.app.github.dev; fi
echo
echo "Jenkins:        $url"
echo "GitHub webhook: $url/github-webhook/"
echo "First password (only needed for the first setup, keep it private):"
docker exec jenkins cat /var/jenkins_home/secrets/initialAdminPassword 2>/dev/null || echo "  already set up"
