#!/usr/bin/env bash
# Adds the Docker Hub credential and the pipeline job to the running "jenkins" container, then starts a build.
# Runs on the Docker host. Reads the Docker Hub access token from DOCKERHUB_TOKEN.
set -euo pipefail
: "${DOCKERHUB_TOKEN:?}"
home=/var/jenkins_home

printf %s "$DOCKERHUB_TOKEN" | docker exec -i jenkins sh -c "umask 077; cat > $home/dockerhub.token"
docker exec -i jenkins sh -c "mkdir -p $home/init.groovy.d && cat > $home/init.groovy.d/campus-library.groovy" <<'GROOVY'
import com.cloudbees.plugins.credentials.CredentialsScope
import com.cloudbees.plugins.credentials.SystemCredentialsProvider
import com.cloudbees.plugins.credentials.domains.Domain
import com.cloudbees.plugins.credentials.impl.UsernamePasswordCredentialsImpl
import jenkins.model.Jenkins

def token = new File('/var/jenkins_home/dockerhub.token')
if (token.exists()) {
    def store = SystemCredentialsProvider.instance.store
    store.getCredentials(Domain.global()).findAll { it.id == 'dockerhub' }.each { store.removeCredentials(Domain.global(), it) }
    store.addCredentials(Domain.global(), new UsernamePasswordCredentialsImpl(
        CredentialsScope.GLOBAL, 'dockerhub', 'Docker Hub access token', System.getenv('DOCKERHUB_USERNAME'), token.text.trim()))
    token.delete()
}

def xml = '''<flow-definition plugin="workflow-job">
  <description>Tests, builds and deploys Campus Library to Azure</description>
  <definition class="org.jenkinsci.plugins.workflow.cps.CpsScmFlowDefinition" plugin="workflow-cps">
    <scm class="hudson.plugins.git.GitSCM" plugin="git">
      <configVersion>2</configVersion>
      <userRemoteConfigs><hudson.plugins.git.UserRemoteConfig>
        <url>https://github.com/azamkhan97144/campus-library</url>
      </hudson.plugins.git.UserRemoteConfig></userRemoteConfigs>
      <branches><hudson.plugins.git.BranchSpec><name>*/main</name></hudson.plugins.git.BranchSpec></branches>
    </scm>
    <scriptPath>Jenkinsfile</scriptPath>
    <lightweight>true</lightweight>
  </definition>
</flow-definition>'''
def job = Jenkins.get().getItem('campus-library') ?:
    Jenkins.get().createProjectFromXML('campus-library', new ByteArrayInputStream(xml.getBytes('UTF-8')))
job.scheduleBuild2(5)
GROOVY

docker restart jenkins >/dev/null
for _ in {1..60}; do
  if curl -sf -o /dev/null http://localhost:8080/login; then break; fi
  sleep 3
done
docker exec jenkins rm -f "$home/init.groovy.d/campus-library.groovy"
if docker exec jenkins test -f "$home/jobs/campus-library/config.xml" && ! docker exec jenkins test -f "$home/dockerhub.token"; then
  echo "SUCCESS: Jenkins has the pipeline and the Docker Hub key. The first build has started."
else
  docker exec jenkins rm -f "$home/dockerhub.token"
  echo "FAILED: Jenkins was not configured. Last log lines:"
  docker logs --tail 40 jenkins 2>&1
  exit 1
fi
