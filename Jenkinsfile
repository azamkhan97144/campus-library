// AZURE_RESOURCE_GROUP, AZURE_WEBAPP_NAME and DOCKERHUB_USERNAME are set on the Jenkins
// container by infra/azure-setup.sh or jenkins/start.sh. Secrets stay in the Jenkins credential store:
// "dockerhub" always, and "azure" only when Jenkins runs outside Azure.
pipeline {
    agent any

    parameters {
        string(name: 'ROLLBACK_TAG', defaultValue: '',
               description: 'Redeploy this existing image tag (e.g. jenkins-abc1234). Leave empty to build main.')
    }
    triggers {
        githubPush()                 // starts at once when a GitHub webhook is set up
        pollSCM('H/2 * * * *')       // otherwise looks for new commits every two minutes
    }
    options {
        disableConcurrentBuilds()
        timestamps()
        timeout(time: 30, unit: 'MINUTES')
    }
    environment {
        IMAGE = "${env.DOCKERHUB_USERNAME}/campus-library"
    }

    stages {
        stage('Source Code Checkout') {
            steps {
                checkout scm
                script {
                    env.TAG = params.ROLLBACK_TAG ?: 'jenkins-' + sh(script: 'git rev-parse HEAD', returnStdout: true).take(7)
                }
                echo "Image tag for this run: ${env.TAG}"
            }
        }
        stage('Dependency Installation') {
            when { expression { !params.ROLLBACK_TAG } }
            steps {
                sh 'python3 -m venv .venv && .venv/bin/pip install -q -r requirements-dev.txt'
            }
        }
        stage('Build') {
            when { expression { !params.ROLLBACK_TAG } }
            steps {
                sh '.venv/bin/python -m compileall -q app wsgi.py'
            }
        }
        stage('Testing') {
            when { expression { !params.ROLLBACK_TAG } }
            steps {
                sh '.venv/bin/python -m pytest -v --junitxml=reports/tests.xml'
            }
            post { always { junit 'reports/tests.xml' } }
        }
        stage('Docker Build') {
            when { expression { !params.ROLLBACK_TAG } }
            steps {
                sh 'docker build -t "$IMAGE:$TAG" --build-arg APP_VERSION="$TAG" --build-arg BUILT_BY=Jenkins .'
            }
        }
        stage('Image Publishing') {
            when { expression { !params.ROLLBACK_TAG } }
            environment { DOCKER_CONFIG = "${env.WORKSPACE_TMP}/docker" }
            steps {
                withCredentials([usernamePassword(credentialsId: 'dockerhub', usernameVariable: 'HUB_USER', passwordVariable: 'HUB_TOKEN')]) {
                    sh '''
                        echo "$HUB_TOKEN" | docker login -u "$HUB_USER" --password-stdin
                        docker push "$IMAGE:$TAG"
                    '''
                }
            }
            post { always { sh 'docker logout || true' } }
        }
        stage('Deployment') {
            steps {
                script {
                    if (env.AZURE_TENANT_ID) {
                        // Jenkins outside Azure: a service principal kept in the Jenkins credential store.
                        withCredentials([usernamePassword(credentialsId: 'azure', usernameVariable: 'AZ_APP', passwordVariable: 'AZ_SECRET')]) {
                            sh 'az login --service-principal --username "$AZ_APP" --password="$AZ_SECRET" --tenant "$AZURE_TENANT_ID" --output none'
                        }
                    } else {
                        // Jenkins on the Azure VM: its managed identity signs in, with no password at all.
                        sh 'az login --identity --output none'
                    }
                }
                sh 'SKIP_VERIFY=1 scripts/deploy.sh "$IMAGE" "$TAG"'
            }
        }
        stage('Verification') {
            steps {
                sh '''
                    host=$(az webapp show -g "$AZURE_RESOURCE_GROUP" -n "$AZURE_WEBAPP_NAME" --query defaultHostName -o tsv)
                    scripts/verify.sh "https://$host" "$TAG"
                '''
            }
        }
    }
    post {
        failure { echo 'Pipeline failed. To recover, run "Build with Parameters" with ROLLBACK_TAG set to the last good tag.' }
    }
}
