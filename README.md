# Ubuntu with Docker + Docker Compose (self-host runner base)

This project builds an Ubuntu 24.04 image with Docker Engine and Docker Compose plugin installed.

## Build and run

```bash
export ACTIONS_RUNNER_URL=https://github.com/joandysson/christian-harp-api
export GITHUB_PAT_TOKEN=SEU_PAT_COM_ACESSO_AO_REPO
export ACTIONS_RUNNER_NAME=docker-self-host
docker compose up -d --build
```

## Use the container

```bash
docker exec -it ubuntu-docker bash
```

Inside the container you can run Docker commands normally:

```bash
docker ps
docker compose version
```

To start the GitHub Actions runner after configuring it (from `/home/runner/actions-runner`):

```bash
./run.sh
```

## Notes

- The container runs Docker-in-Docker and requires `privileged: true`.
- The Docker data is persisted in the `ubuntu_docker_data` volume.
- Startup configures the GitHub Actions runner only when needed. If `GITHUB_PAT_TOKEN`, `GH_TOKEN`, or `GITHUB_TOKEN` is provided, startup creates a fresh runner registration token through the GitHub API before running `config.sh`.
- Default user is `runner` (passwordless sudo). Use `sudo -i` if you need root.
- If you plan to install the GitHub Actions runner here, follow GitHub's runner setup inside the container.
