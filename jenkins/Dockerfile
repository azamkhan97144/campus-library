# Jenkins controller with the tools the pipeline needs: Python, the Docker CLI and the Azure CLI.
FROM jenkins/jenkins:lts-jdk21
USER root
RUN apt-get update && apt-get install -y --no-install-recommends python3-venv \
    && rm -rf /var/lib/apt/lists/* \
    && python3 -m venv /opt/az && /opt/az/bin/pip install -q --no-cache-dir azure-cli \
    && ln -s /opt/az/bin/az /usr/local/bin/az
COPY --from=docker:29-cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker:29-cli /usr/local/libexec/docker/cli-plugins/docker-buildx /usr/local/libexec/docker/cli-plugins/docker-buildx
USER jenkins
RUN jenkins-plugin-cli --plugins workflow-aggregator git github credentials-binding junit timestamper pipeline-stage-view
