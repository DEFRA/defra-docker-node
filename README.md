![Build](https://github.com/defra/defra-docker-node/actions/workflows/build-scan-push.yml/badge.svg)
![Nightly Scan](https://github.com/defra/defra-docker-node/actions/workflows/nightly-scan.yml/badge.svg)
![Auto Update](https://github.com/defra/defra-docker-node/actions/workflows/auto-update.yml/badge.svg)
[![Quality Gate Status](https://sonarcloud.io/api/project_badges/measure?project=DEFRA_defra-docker-node&metric=alert_status)](https://sonarcloud.io/summary/new_code?id=DEFRA_defra-docker-node)
[![Bugs](https://sonarcloud.io/api/project_badges/measure?project=DEFRA_defra-docker-node&metric=bugs)](https://sonarcloud.io/summary/new_code?id=DEFRA_defra-docker-node)
[![Code Smells](https://sonarcloud.io/api/project_badges/measure?project=DEFRA_defra-docker-node&metric=code_smells)](https://sonarcloud.io/summary/new_code?id=DEFRA_defra-docker-node)
[![Duplicated Lines (%)](https://sonarcloud.io/api/project_badges/measure?project=DEFRA_defra-docker-node&metric=duplicated_lines_density)](https://sonarcloud.io/summary/new_code?id=DEFRA_defra-docker-node)

# Docker Node.js

This repository contains Node.js parent Docker image source code for Defra.

The following table lists the versions of node available, and the parent Node.js image they are based on:

| Node version  | Parent image       |
| ------------- | -----------------  |
| 22.24.0       | 22.24.0-alpine3.24 |
| 24.24.0       | 24.24.0-alpine3.24 |
| 26.15.0       | 26.15.0-alpine3.24 |

Two parent images are created for each version:

- `defradigital/node`
- `defradigital/node-development`

It is recommended that services use [multi-stage builds](https://docs.docker.com/develop/develop-images/multistage-build) to produce production and development images, each extending the appropriate parent, from a single Dockerfile.

### Example file

[`examples/Dockerfile`](https://github.com/DEFRA/defra-docker-node/tree/main/examples) shows how the parent images can be extended for a Node service, with `development` and `production` targets. There's no separate stage for running tests — run `npm test` directly, on the host or in CI, against the same source tree used by the `development` stage. If your service has no build step, delete the `RUN npm run build` lines and copy from the `development` stage directly in the production stage instead of from `production-build`.

## Building a service on these images

### Multi-stage builds

A production image does not need dev dependencies, test files or a watch command, whereas a development image does. Use one Dockerfile with a stage for each, so each can be targeted for its purpose:

- `development` extends `defradigital/node-development`. It installs dev dependencies, copies the source and runs with hot reload.
- `production` extends `defradigital/node`. It is the lean deployable artifact: production dependencies only, read-only application files, run as the non-root `node` user.

The [example Dockerfile](examples/Dockerfile) shows both. Points to note:

- **Use the same parent version for both stages**, set once with `ARG PARENT_VERSION`. The tag format is described under [Versioning](#versioning).
- **Use `npm ci`, not `npm install`.** `npm ci` installs exactly what is in `package-lock.json`, giving reproducible builds. Use `npm ci --omit=dev` in the production stage to exclude dev dependencies.
- **Set `ENV TZ`** so container timestamps match the expected timezone.

### Pin the base image version

- **Pin the base image version.** Never depend on `latest`. An unpinned tag makes builds non-reproducible and can pull in changes you did not ask for.
- **Let a bot do the chasing.** Enable Dependabot for the `docker` ecosystem. Version bumps then arrive as pull requests and your test suite decides whether they are safe. Nobody should be watching this repository by hand.
- **Watch out for `ARG` in `FROM`.** Dependabot reads the tag literally, so `FROM defradigital/node:${PARENT_VERSION}` is invisible to it and will never be updated. If you use Dependabot, write the version out in each `FROM` line instead. The small duplication across stages is worth it. (The example in this repository uses `ARG PARENT_VERSION` because this repository's own [auto-update](#automated-version-updates) workflow bumps it.)

### Run as a non-root user

Containers must run as a non-root user. The images provide a `node` user. Switch to it with `USER node` before the container's `CMD` runs so the process has the least privilege it needs. Both parent images already default to `USER node`, so you only need to switch back after any step that temporarily uses `USER root`.

### File ownership and write permissions

Security scanners such as SonarQube flag application files that the running user can write to (see [SonarSource rule S6504](https://rules.sonarsource.com/docker/type/Security%20Hotspot/RSPEC-6504/)). A running process should not be able to modify its own application code, as this reduces the impact of a compromised process.

`COPY --chown=node:node` makes the running `node` user the owner, which grants write access. `COPY` also preserves the source file permissions, so changing ownership alone does not reliably remove write access. To guarantee read-only application files in the **production** stage:

1. Copy files as `root` with `COPY --chown=root:root`.
2. Explicitly remove write permissions with `RUN chmod -R a-w /home/node`.
3. Switch to the non-root user with `USER node`.

Because the `node` user neither owns the files nor has write permission, the application code is read-only at runtime. This is preferable to `chmod 755`, which still leaves the owner able to write.

```dockerfile
COPY --from=production-build --chown=root:root /home/node/src/ ./src/
RUN npm ci --omit=dev
RUN chmod -R a-w /home/node
USER node
```

> **Apply read-only ownership to the production stage only.** In the `development` stage keep `COPY --chown=node:node` and do **not** run `chmod -R a-w`. Watch mode, tests and coverage reports all need to write to the container filesystem, so a read-only development image breaks the inner loop. Scanners may flag the development stage for the missing `chmod`; that is acceptable for a local-only image.

> **Some processes legitimately need to write at runtime.** A service might write to a mounted `tmp` directory or a cache such as `node_modules/.cache`. Where this is required, define and secure those specific writable locations (for example a dedicated mounted volume) rather than making the whole application tree writable. Consider whether your service has this need before applying blanket read-only permissions.

### .dockerignore

A `.dockerignore` file is a security control as well as an optimisation. It stops local files such as `.env` and `.git` being copied into an image, and keeps images small. Every service should have one. As a minimum it should exclude `.git`, `.env`, `node_modules` and test files. Also list `.env` in `.gitignore` and commit a `.env.example` instead.

An [example `.dockerignore`](examples/.dockerignore) is provided alongside the example Dockerfile.

### Bind mount source for reload

Where the application runs in a container during development, mount the source you want watched so changes are picked up without a rebuild:

```yaml
volumes:
  - ./src:/home/node/src
```

The Defra base images set `WORKDIR /home/node`, so application source lives at `/home/node/src` and dependencies at `/home/node/node_modules`. Because the mount targets `/home/node/src` only, the image's `node_modules` is never shadowed. If your service uses a different working directory, adjust the mount target to match your Dockerfile.

Bind only what needs watching. Do not bind `node_modules`, because the host and the image can hold different platform binaries, and there is no value in binding files such as a `README`. A rebuild is still needed when dependencies change.

### Debugging in VS Code

Where the application runs on the host, debug it directly with a normal launch configuration. Where you need to debug a process running inside a container, use an attach configuration. Commit it to `.vscode/launch.json` so it works from a clean clone.

The container must run the app with the inspector enabled and bound to all interfaces (`node --inspect=0.0.0.0`) on the debug port exposed in the Compose file (the example Dockerfile exposes `9229`). Bound to `127.0.0.1`, it will not accept a connection from the host.

```json
{
  "name": "Docker: Attach",
  "type": "node",
  "request": "attach",
  "restart": true,
  "port": 9229,
  "localRoot": "${workspaceFolder}",
  "remoteRoot": "/home/node",
  "skipFiles": [
    "<node_internals>/**",
    "**/node_modules/**"
  ]
}
```

`restart: true` reattaches the debugger when watch mode restarts the app. `localRoot` and `remoteRoot` map a breakpoint in the editor to a line inside the container; get them wrong and breakpoints silently never bind.

When running several services together, give each a unique host debug port (for example 9229, 9230, 9231) mapped to the container's inspector port, so you can attach to more than one at a time.

## Supported Node.js versions

Services should use the latest LTS version of Node.js.

As such, the maintained parent images will align to the versions of LTS still receiving security updates.

## Internal CA certificates

The image includes the certificate for the internal [CA](https://en.wikipedia.org/wiki/Certificate_authority) so that traffic can traverse the network without encountering issues.

## Versioning

Images should be tagged according to the Dockerfile version and the version of Node on which the image is based. For example, for Dockerfile version `1.0.0` based on Node `12.16.0`, the built image would be tagged `1.0.0-node12.16.0`.

Any new features or changes to supported Node or Alpine versions will be published as `minor` version updates.  Any breaking changes to dependencies or how images can be consumed will be published as `major` updates.

## CI/CD

On commit GitHub Actions will build both `node` and `node-development` images for the Node.js versions listed in the [image-matrix.json](image-matrix.json) file, and perform a vulnerability scan as described below.

In addition a commit to the main branch will push the images to the [defradigital](https://hub.docker.com/u/defradigital) organisation in Docker Hub using the version tag specified in the [JOB.env](JOB.env) file. This tag is bumped automatically by the auto-update workflow (see below).

In addition to the version, the images will also be tagged with the contents of the `tags` array from [image-matrix.json](image-matrix.json) when pushed to Docker Hub.

## Image vulnerability scanning

A GitHub Action runs a nightly scan of the images published to Docker Hub using [Anchore Grype](https://github.com/anchore/grype/) and [Aqua Trivy](https://www.aquasec.com/products/trivy/), and every push to a branch scans the image before it can be released.

A build is only blocked by vulnerabilities that have a fix available, so unpatchable findings do not stop delivery. The nightly scan records every finding, fixable and unfixable, in a single tracking issue labelled `security-scan`.

For more details see [Image Scanning](IMAGE_SCANNING.md)

## Software Bill of Materials (SBOM)

On every push to `main`, each production image variant has an SBOM generated from its actual container contents using [Syft](https://github.com/anchore/syft) (via [anchore/sbom-action](https://github.com/anchore/sbom-action)), which is:

- submitted to this repository's Dependency graph, so vulnerable OS packages and runtime dependencies show up alongside Dependabot alerts, and
- uploaded as a downloadable workflow artifact for that run.

The image pushed to Docker Hub also carries the same SBOM as a build attestation (`docker buildx build --sbom=true`). You can inspect it directly from the published image without pulling it:

```
docker buildx imagetools inspect defradigital/node:<tag> --format '{{json (index .SBOM "linux/amd64").SPDX}}'
```

### Retiring a version

Each supported Node major version submits its SBOM to the Dependency Graph under its own
correlator (`docker-image-node-<major>`), and GitHub only ever shows the *latest* submission
for a given correlator. So if a version is simply deleted from [image-matrix.json](image-matrix.json)
once it drops out of LTS, nothing ever submits again for that correlator, and the Dependency
Graph (and any Dependabot alerts derived from it) would keep showing that version's packages
forever, frozen at whatever they were on its last build.

To retire a version cleanly, run [`scripts/retire-version.sh`](scripts/retire-version.sh) with
the major version, e.g. `./scripts/retire-version.sh 22`. It removes the version from
`image-matrix.json` and the table above, and submits an empty snapshot for that version's
correlator to clear it from the Dependency Graph. Review the resulting diff, then commit it and
open a PR as normal. Requires `jq` and an authenticated `gh` CLI.

## Automated version updates

The [auto-update](/.github/workflows/auto-update.yml) workflow runs nightly. It checks for new releases of Node.js (and their Alpine images) and of the npm CLI, and when it finds one it opens a pull request that bumps the affected versions across the [image-matrix.json](image-matrix.json), [JOB.env](JOB.env), [Dockerfile](Dockerfile), [README.md](README.md) and the [examples](examples).

Because unfixable vulnerabilities no longer block a build (see [Image Scanning](IMAGE_SCANNING.md)), these pull requests normally pass the scan on their own. Once a reviewer approves, the PR merges automatically and the new images are published.

## Repository setup

The automation relies on a few repository settings:

- **Branch protection on `main`**: add `required-check` (from the build-scan-push workflow) as a required status check. It is a single, stable check that passes only when every image in the matrix has built and scanned cleanly, so it stays valid across version bumps. The individual matrix jobs are named per version and cannot be pinned directly.
- **Allow auto-merge**: enable it under *Settings → General → Pull Requests* so update PRs can merge once approved and green.
- **Pull request review**: keep review required. Update PRs still need a single human approval; the `required-check` gate is the security backstop.
- **`security-scan` label**: create it once. The nightly scan uses it to find and update its single tracking issue.
- **Secrets and variables**: `DOCKER_USERNAME`, `DOCKER_TOKEN`, `APP_ID`, `APP_PRIVATE_KEY` and the `PR_REVIEW_TEAM` variable are already configured and used by the workflows.

## Building images locally

To build the images locally, run:
```
docker build --no-cache --target <target> .
```
(where `<target>` is either `development` or `production`).

This will build an image using the default `BASE_VERSION` as set in the [Dockerfile](Dockerfile).

## Licence

THIS INFORMATION IS LICENSED UNDER THE CONDITIONS OF THE OPEN GOVERNMENT LICENCE found at:

<http://www.nationalarchives.gov.uk/doc/open-government-licence/version/3>

The following attribution statement MUST be cited in your products and applications when using this information.

> Contains public sector information licensed under the Open Government license v3

### About the licence

The Open Government Licence (OGL) v3.0 was developed by the The National Archives to enable information providers in the public sector to license the use and re-use of their information under a common open licence.

It is designed to encourage use and re-use of information freely and flexibly, with only a few conditions.
