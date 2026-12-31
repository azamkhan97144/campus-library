# Campus Library

A small library management system, deployed to Microsoft Azure by two independent CI/CD pipelines: **Jenkins** and **GitHub Actions**.

## Features

| Module | What it does |
| --- | --- |
| Books | Add books, search by title, author or ISBN, see how many copies are available |
| Members | Register members, see how many books each one has on loan |
| Loans | Lend a book for 21 days, return it, flag overdue loans, refuse to lend a copy that is already out |
| Dashboard | Totals and the most urgent open loans |

`/health` reports whether the app and its database work. `/version` reports which image is running and which pipeline built it.

## Technologies

Python 3.13, Flask, SQLite, Gunicorn, pytest, Docker, Docker Hub, Jenkins, GitHub Actions, Azure App Service, Azure Monitor.

## Run it locally

```bash
python3 -m venv .venv
.venv/bin/pip install -r requirements-dev.txt
.venv/bin/python -m pytest
.venv/bin/flask --app wsgi run --port 8000
```

On Windows, use `.venv\Scripts\` in place of `.venv/bin/`. Then open http://localhost:8000.

## Run it in Docker

```bash
docker build -t campus-library .
docker run -d --name library -p 8000:8000 -e APP_ENV=development campus-library
docker logs library
docker stop library && docker rm library
```

`.env.example` lists the settings. Copy it to `.env` and add `--env-file .env` to use your own.

## How deployment works

![System architecture](docs/diagrams/architecture.png)

More diagrams: [Jenkins pipeline](docs/diagrams/jenkins-pipeline.png), [GitHub Actions pipeline](docs/diagrams/github-actions-pipeline.png).

[Project report (PDF)](docs/report/Campus-Library-Report.pdf) and [screenshots](docs/screenshots).

A push to `main` starts both pipelines. Each one tests the code, builds an image, pushes it to Docker Hub, points the same Azure web app at it, and then checks that `/version` reports the new commit.

| | Jenkins | GitHub Actions |
| --- | --- | --- |
| Defined in | `Jenkinsfile` | `.github/workflows/ci.yml`, `deploy.yml` |
| Runs on | Our own Azure VM | GitHub-hosted runners |
| Started by | GitHub webhook | Built-in push and pull request events |
| Signs in to Azure with | The VM's managed identity | OpenID Connect (OIDC) |
| Image tag | `jenkins-<commit>` | `gha-<commit>` |

Neither pipeline stores an Azure password. The only stored secret is a Docker Hub access token.

If both pipelines run for one push, whichever finishes last is the one left running. Both images come from the same commit, so the app is the same.

### Set up Azure

In [Azure Cloud Shell](https://shell.azure.com) (Bash), clone this repository, enter its folder, and run:

```bash
bash infra/azure-setup.sh
```

It asks for your Docker Hub username and public IP address, creates the web app, the Jenkins VM, both identities and a health alert, then prints the values to enter in GitHub.

### Recover from a bad release

1. Find the last good image tag on Docker Hub or in an earlier pipeline run.
2. GitHub Actions: **Actions > Deploy to Azure > Run workflow**, and enter it as `rollback_tag`.
   Jenkins: **Build with Parameters**, and enter it as `ROLLBACK_TAG`.
3. The pipeline skips the build, redeploys that image and verifies it.

### Monitor the app

```bash
az webapp log tail -g rg-campus-library -n <web app name>
```

Azure App Service calls `/health` every minute, and an Azure Monitor alert fires when it fails.

## Known limits

- The SQLite database lives inside the container, so a new deployment starts again from the demo data. A production version would use Azure Database for PostgreSQL.
- There is no login, because this project is about the pipelines. Do not enter real personal data.
- Jenkins runs over plain HTTP, open only to one IP address and GitHub's webhook servers. It can control Docker on its VM, so use that VM for nothing else.
