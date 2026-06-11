// Generic "deploy any dockerized app" pipeline.
//
// Contract for deployable repos: they must contain a compose file
// (default docker-compose.prod.yml) whose public-facing services
//   * join the external "web" network, and
//   * carry Traefik labels routing Host(`${APP_DOMAIN}`) with certresolver "le".
// The pipeline passes APP_DOMAIN into compose; Traefik handles routing + HTTPS.

pipeline {
    agent any

    options {
        disableConcurrentBuilds()
        timestamps()
    }

    parameters {
        string(name: 'REPO_URL',
               defaultValue: 'https://github.com/jalalgallaf/cv-generator-platform.git',
               description: 'Git repository to deploy')
        string(name: 'BRANCH',
               defaultValue: 'main',
               description: 'Branch to deploy')
        string(name: 'APP_NAME',
               defaultValue: 'cv',
               description: 'Short app id. Used as the compose project name and (unless ROOT_DOMAIN) the subdomain: <APP_NAME>.<DOMAIN>')
        string(name: 'DOMAIN',
               defaultValue: 'cvcrafthq.com',
               description: 'Base domain. DNS for it (ideally a wildcard) must point at this server.')
        booleanParam(name: 'ROOT_DOMAIN',
               defaultValue: false,
               description: 'Serve the app at the bare DOMAIN instead of APP_NAME.DOMAIN')
        string(name: 'COMPOSE_FILE',
               defaultValue: 'docker-compose.prod.yml',
               description: 'Compose file inside the repo to deploy with')
        string(name: 'ENV_CREDENTIALS_ID',
               defaultValue: 'cv-env',
               description: 'Optional Jenkins "secret file" credential copied to .env in the workspace (DB passwords etc). Leave empty for none.')
    }

    environment {
        APP_HOST = "${params.ROOT_DOMAIN ? params.DOMAIN : params.APP_NAME + '.' + params.DOMAIN}"
    }

    stages {
        stage('Checkout') {
            steps {
                echo "Deploying ${params.REPO_URL} @ ${params.BRANCH} -> https://${env.APP_HOST}"
                git branch: params.BRANCH, url: params.REPO_URL
            }
        }

        stage('Secrets') {
            when { expression { params.ENV_CREDENTIALS_ID?.trim() } }
            steps {
                withCredentials([file(credentialsId: params.ENV_CREDENTIALS_ID, variable: 'ENV_FILE')]) {
                    sh 'cp "$ENV_FILE" .env && chmod 600 .env'
                }
            }
        }

        stage('Validate') {
            steps {
                sh '''
                    test -f "$COMPOSE_FILE" || { echo "ERROR: $COMPOSE_FILE not found in repo — see the repo contract in the deploy-pipeline README"; exit 1; }
                    APP_DOMAIN="$APP_HOST" docker compose -f "$COMPOSE_FILE" -p "$APP_NAME" config -q
                '''
            }
        }

        stage('Build') {
            steps {
                sh 'APP_DOMAIN="$APP_HOST" docker compose -f "$COMPOSE_FILE" -p "$APP_NAME" build --pull'
            }
        }

        stage('Deploy') {
            steps {
                sh 'APP_DOMAIN="$APP_HOST" docker compose -f "$COMPOSE_FILE" -p "$APP_NAME" up -d --remove-orphans'
            }
        }

        stage('Verify') {
            steps {
                // Generous retry window: first deploy includes Let's Encrypt
                // issuance and app boot (Flyway migrations, Keycloak import...).
                sh '''
                    echo "Waiting for https://$APP_HOST ..."
                    for i in $(seq 1 60); do
                        if curl -fskL --max-time 10 -o /dev/null "https://$APP_HOST"; then
                            echo "UP: https://$APP_HOST"
                            exit 0
                        fi
                        sleep 5
                    done
                    echo "ERROR: https://$APP_HOST not responding after 5 minutes"
                    APP_DOMAIN="$APP_HOST" docker compose -f "$COMPOSE_FILE" -p "$APP_NAME" ps
                    APP_DOMAIN="$APP_HOST" docker compose -f "$COMPOSE_FILE" -p "$APP_NAME" logs --tail 50
                    exit 1
                '''
            }
        }
    }

    post {
        success {
            echo "Deployed: https://${env.APP_HOST}"
        }
        always {
            // Drop dangling layers from rebuilds; keeps disk usage flat.
            sh 'docker image prune -f || true'
        }
    }
}
