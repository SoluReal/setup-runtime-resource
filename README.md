# setup-runtime-resource

A [Concourse](https://github.com/concourse/concourse) resource to setup a runtime environment for your tasks. This
resource is inspired by the setup github actions like [actions/setup-java](https://github.com/actions/setup-java)
and [actions/setup-node](https://github.com/actions/setup-node).

It builds a lightweight Debian rootfs with the tools you need without
requiring root. Due to concourse resource caching, the rootfs is only created once and reused for subsequent tasks.

Previously teams created their own images, pushed them to a registry and used them in their pipelines. This resource
provides a more convenient way to setup a runtime environment for your tasks without the need for a build step and a
registry.

## How it can be used with Concourse

To use this resource in your Concourse pipeline, you need to define the resource type and then the resource itself.

```yaml
resource_types:
  - name: setup-runtime-resource
    type: registry-image
    source:
      repository: SoluReal/setup-runtime-resource
      tag: latest

resources:
  - name: setup-runtime
    type: setup-runtime-resource
    source:
      java:
        version: 21
      maven:
        version: 3.9.6
      testcontainers:
        enabled: true
```

In your job, you can use the resource as an image for your task:

```yaml
jobs:
  - name: build
    plan:
      - in_parallel:
          - get: setup-runtime
          - get: my-source-code
      - task: build-project
        image: setup-runtime
        privileged: true # Required for Testcontainers/Docker
        config:
          platform: linux
          args:
            - -ec
            - |
              cd my-source-code
              mvn clean install
```

## Global resources

If you are using the same resource configuration for multiple pipelines, you benefit a lot
from [concourse global resources](https://concourse-ci.org/global-resources.html). Run your concours web instance with
`--enable-global-resources`.

## Options

The resource `source` configuration supports the following options:

| Option                        | Description                                                                                                               | Default |
|-------------------------------|---------------------------------------------------------------------------------------------------------------------------|---------|
| `dependencies`                | A list of Debian packages to install. `ca-certificates` is always installed.                                              | `[]`    |
| `hook`                        | A bash script to run inside the rootfs during creation.                                                                   | `""`    |
| `verbose`                     | Enable verbose logging during rootfs creation.                                                                            | `false` |
| `debug`                       | Enable debug mode, providing info like cache size at shutdown.                                                            | `false` |
| `sdkman.enabled`              | Enable SDKMAN.                                                                                                            | `false` |
| `java.version`                | The default Java version to install via SDKMAN. Look at the candidate list for java.                                      | `""`    |
| `java.extra_versions`         | A list of additional Java versions to install. Use `sdk use java <version>` in your code to switch to that version.       | `[]`    |
| `maven.version`               | The Maven version to install via SDKMAN.                                                                                  | `""`    |
| `maven.wrapper`               | Ensure Maven cache environment variables are set even if `maven.version` is not provided (for use with Maven wrapper).    | `false` |
| `gradle.version`              | The Gradle version to install via SDKMAN.                                                                                 | `""`    |
| `gradle.wrapper`              | Ensure Gradle cache environment variables are set even if `gradle.version` is not provided (for use with Gradle wrapper). | `false` |
| `python.version`              | The Python version to install with [uv](#python), e.g. `3.12` (latest patch) or `3.12.2`.                                 | `""`    |
| `uv.enabled`                  | Install [uv](#python) without a Python, so a task picks one with `.python-version`.                                       | `false` |
| `golang.version`              | The Go version to install.                                                                                                | `""`    |
| `rustup.enabled`              | Install [rustup](#rust) without a toolchain, so `rust-toolchain.toml` picks one.                                          | `false` |
| `rust.version`                | The Rust toolchain to install with [rustup](#rust), e.g. `1.100.1` or `stable`.                                           | `""`    |
| `rust.components`             | Extra components for `rust.version`, e.g. `[clippy, rustfmt]`.                                                            | `[]`    |
| `nvm.enabled`                 | Enable NVM.                                                                                                               | `false` |
| `nodejs.version`              | The Node.js version to install via NVM.                                                                                   | `""`    |
| `nodejs.yarn.version`         | The Yarn version to install.                                                                                              | `""`    |
| `nodejs.pnpm.version`         | The PNPM version to install.                                                                                              | `""`    |
| `nodejs.bun.version`          | The bun version to install.                                                                                               | `""`    |
| `testcontainers.enabled`      | Enable Docker-in-Docker support for Testcontainers. You need to start the task with `privileged: true`                    | `false` |
| `testcontainers.rootless`     | Run a rootless podman daemon instead of dockerd (see [Rootless testcontainers](#rootless-testcontainers) below).          | `false` |
| `telemetry.enabled`           | Set to `false` to disable telemetry (if any).                                                                             | `true`  |
| `minimal_image`               | Strip build/IDE-only content to shrink the rootfs (see [Minimal image](#minimal-image) below).                            | `false` |
| `dependency_download_retries` | Number of times to retry a failed download during rootfs creation (see [Retries](#retries)). `0` disables retries.        | `0`     |

## Tasks run as a non-root user

Tasks using this resource run as the unprivileged `runtime` user (uid 1000), not as `root`. `HOME` is
`/home/runtime`, and the runtimes installed under `/var/runtimes` are owned by that user so `sdk install`,
`nvm install` and `uv python install` still work at task time. Concourse chowns input, output and cache volumes to the task user
([concourse/concourse#9593](https://github.com/concourse/concourse/pull/9593), Concourse 8.3.0+), so steps around your
task keep working unchanged.

The one exception is `testcontainers.enabled: true` with `testcontainers.rootless: false`: `dockerd` needs real root, so
that combination still runs the task as `root`. Prefer
[rootless testcontainers](#rootless-testcontainers) instead.

The rootfs has no package manager: apt is removed during the build, so neither the `hook` nor a task can
`apt-get install`. List Debian packages in `dependencies` instead. `dpkg --print-architecture` still works.

## Minimal image

When `minimal_image: true` is set, the resource strips content from the rootfs that isn't needed to compile or
run code, but is not safe to remove unconditionally for every user:

- Every installed JDK's `lib/jmods` (only used by the `jlink` tool to build a custom trimmed Java runtime) and
  `lib/src.zip` (the JDK's own source archive, used only by IDEs for source lookup/hover-docs).
- Go's own `test/` (the Go compiler's test suite) and `api/` (API-compatibility check data) directories - not
  used by `go build`, `go test`, or `go vet` on your code.
- Node's `include/` (V8 + Node headers) - only used by `node-gyp` to compile native addons (e.g. `bcrypt`,
  `sharp`), not to run `node`/`npm`/`yarn`/`pnpm`.
- dpkg's helper tools (`dpkg-*`), which can't run anyway without the dpkg database.

This can shave several hundred MB off the rootfs. It's opt-in and defaults to `false` because if your pipeline
actually runs `jlink` against the installed JDK or compiles native npm addons, this will break it. This may
become the default in a future 1.x release once it's had more real-world exposure; until then, opt in
explicitly if you want the smaller image.

## Retries

By default, `setup-runtime-resource` does not retry failed downloads (SDKMAN, NVM, bun, uv, Go, and the
Docker apt key) - a transient network error during rootfs creation fails the resource straight away. Set
`dependency_download_retries` to have it retry those downloads:

```yaml
source:
  dependency_download_retries: 3
```

Downloads use curl's own `--retry`, which backs off exponentially between attempts (1s, 2s, 4s, ..., capped at 10
minutes). The SDKMAN installer, `sdk install`, `nvm install` and `corepack prepare` download without retries, so a
failed install is rerun up to that many times, 5s apart (SDKMAN itself from scratch).

## Supported runtime options

The generated rootfs supports a couple of runtime environment variables. These runtime environment variables
are only applied if a bash script is executed.

```yaml
jobs:
  - name: build
    plan:
      - get: setup-runtime
      - task: build-project
        image: setup-runtime
        params:
          DEBUG: true # Specify the params here.
        config:
          platform: linux
          run:
            path: bash
            args:
              - -ec
              - |
                echo "Hello from setup-runtime-resource!"              
```

The following runtime environment variables are available:

| Option              | Description                                                             | Default |
|---------------------|-------------------------------------------------------------------------|---------|
| `DEBUG`             | Enable debug loggging on runtime                                        | `false` |
| `ENABLE_CACHE`      | Enable caching                                                          | `true`  |

## Docker registry logins

When `testcontainers.enabled: true`, you can log the task in to one or more Docker registries
before your task script runs, using numbered params:

```yaml
jobs:
  - name: build
    plan:
      - get: setup-runtime
      - task: build-project
        image: setup-runtime
        privileged: true
        params:
          DOCKER_LOGIN_1_REGISTRY: index.docker.io
          DOCKER_LOGIN_1_USERNAME: ((dockerhub-username))
          DOCKER_LOGIN_1_PASSWORD: ((dockerhub-password))
          DOCKER_LOGIN_2_REGISTRY: registry.example.com
          DOCKER_LOGIN_2_USERNAME: ((example-registry-username))
          DOCKER_LOGIN_2_PASSWORD: ((example-registry-password))
        config:
          platform: linux
          run:
            path: bash
            args:
              - -ec
              - docker pull registry.example.com/some/image
```

Numbering starts at `1` and must be contiguous; the first missing `DOCKER_LOGIN_<n>_REGISTRY`
stops the loop. Logins run for both dockerd and rootless podman (via the `podman-docker` shim),
and complete before your task's own script starts executing. A failed login is tried up to 5 times with
increasing pauses, unless the registry rejects the credentials. If no `DOCKER_LOGIN_*` params are
set, this is a no-op.

## SDKMAN

[SDKMAN](https://sdkman.io/) is used to install JVM related tools. The `.sdkmanrc` file is supported by this resource.
This way you can include the used JDK version in source control and let it be updated by
e.g. [renovatebot](https://docs.renovatebot.com/).

Example resource configuration:

```yaml
resources:
  - name: setup-runtime
    type: setup-runtime-resource
    source:
      sdkman:
        enabled: true
```

Job example:

```yaml
jobs:
  - name: build
    plan:
      - in_parallel:
          - get: setup-runtime
          - get: my-source-code
      - task: build-project
        image: setup-runtime
        config:
          platform: linux
          args:
            - -ec
            - |
              cd my-source-code
              sdk env install
              ./mvnw clean install
```

## NVM

[nvm](https://github.com/nvm-sh/nvm) is used to install and manage Node.js versions. The `.nvmrc` file is supported by
this resource. This allows you to commit the required Node.js version to source control and keep it up to date using
tools like [renovatebot](https://docs.renovatebot.com/).

Example resource configuration:

```yaml
resources:
  - name: setup-runtime
    type: setup-runtime-resource
    source:
      nvm:
        enabled: true
```

Job example:

```yaml
jobs:
  - name: build
    plan:
      - in_parallel:
          - get: setup-runtime
          - get: my-source-code
      - task: build-project
        image: setup-runtime
        config:
          platform: linux
          args:
            - -ec
            - |
              cd my-source-code
              nvm install
              # Enable corepack (optional)
              corepack enable
              npm ci
              npm run build
```

## Python

`python.version` installs a prebuilt CPython (`3.12` means its newest patch) with [uv](https://docs.astral.sh/uv/);
`python`, `python3` and `uv` are on the `PATH`.

A plain `pip install` is refused ([PEP 668](https://peps.python.org/pep-0668/)): use `uv venv` + `uv pip install`, or
`uv sync`. Packages are cached between builds. A `.python-version` or `requires-python` is honoured by `uv run`,
`uv sync` and `uv venv`; a bare `python` stays the `python.version` interpreter. `uv.enabled` installs only uv:
the task's `uv python install` then fetches the interpreter, whose archive is cached.

Example resource configuration:

```yaml
resources:
  - name: setup-runtime
    type: setup-runtime-resource
    source:
      python:
        version: "3.12"
```

Job example:

```yaml
jobs:
  - name: build
    plan:
      - in_parallel:
          - get: setup-runtime
          - get: my-source-code
      - task: build-project
        image: setup-runtime
        config:
          platform: linux
          args:
            - -ec
            - |
              cd my-source-code
              uv venv
              uv pip install -r requirements.txt
              uv run pytest
```

## Rust

With `rustup.enabled`, your project picks the Rust version in a `rust-toolchain.toml`, and rustup installs it the first
time you run `cargo`:

```yaml
resources:
  - name: setup-runtime
    type: setup-runtime-resource
    source:
      rustup:
        enabled: true
```

```toml
# rust-toolchain.toml
[toolchain]
channel = "1.100.1"
components = ["clippy", "rustfmt"]
```

Toolchains are kept in the task cache and installed once per worker, so a floating channel (`stable`, `nightly`) stays at
what that worker first installed; pin a version to keep workers equal.

Alternatively, `rust.version` bakes a toolchain (rustup's `minimal` profile plus `rust.components`) into the image. A
`rust-toolchain.toml` still wins, but a different version named there is downloaded on every build.

Crates and intermediate build output are cached; your binaries stay in `./target`. Caching build output needs Rust 1.91
or newer. Because cargo decides what to rebuild by file timestamps, when the task's working directory holds a
Cargo project the resource touches all files in it at task start, so your own crates are always compiled and dependencies
are reused.

Cargo's `config.toml` and credentials are taken from the image (e.g. written by your `hook`) at every task start, and
credentials are removed from the cache when the task ends.

## Gradle

Gradle can be either installed at resource gathering time or at runtime using the gradlew wrapper.

The gradle.properties file is generated automatically to configure caching variables.

To override the gradle.properties use:

```yaml
jobs:
  - name: build
    plan:
      - get: setup-runtime
      - task: build-project
        image: setup-runtime
        params:
          # This will replace the default value
          GRADLE_PROP_org_gradle_parallel: false
          GRADLE_PROP_org.gradle.jvmargs: -Xmx4096
        config:
          platform: linux
          run:
            path: bash
            args:
              - -ec
              - |
                echo "Hello from setup-runtime-resource!"
```

## Caching

This resource tries to be a batteries included resource for building and testing your projects
with [Concourse CI](https://github.com/concourse/concourse). The resource tries to configure as much package managers
as possible to let it work with concourse caching.

Please open an issue if your package manager is not supported or not working for your usecase.

### Where the caches live

Add a task cache to your task and the resource points each package manager at it, under `$CACHE_DIRECTORY`
(`cache/` in the task's working directory by default):

```yaml
caches:
  - path: cache
```

| Tool | Location |
| --- | --- |
| Maven | `$CACHE_DIRECTORY/maven` (`MAVEN_USER_HOME`): the local repository and the distributions `mvnw` downloads |
| Gradle | `$CACHE_DIRECTORY/gradle` (`GRADLE_USER_HOME`): dependencies, wrapper distributions and the build cache |
| npm, yarn, pnpm | `$CACHE_DIRECTORY/npm`, `$CACHE_DIRECTORY/yarn`, `$CACHE_DIRECTORY/pnpm` |
| SDKMAN | `$CACHE_DIRECTORY/sdkman-archives`: the archives `sdk install` fetches, so a `.sdkmanrc` version is not downloaded again |
| nvm | `$CACHE_DIRECTORY/nvm-downloads`: the Node.js archives `nvm install` fetches, so a `.nvmrc` version is not downloaded again |
| uv | `$CACHE_DIRECTORY/uv` (`UV_CACHE_DIR`): the packages `uv pip install` and `uv sync` download, and the interpreter archives `uv python install` fetches (`UV_PYTHON_CACHE_DIR`) |
| cargo | `$CACHE_DIRECTORY/cargo` (`CARGO_HOME`): downloaded crates; `$CACHE_DIRECTORY/cargo-build` (`CARGO_BUILD_BUILD_DIR`): intermediate build output |
| rustup | `$CACHE_DIRECTORY/rustup` (`RUSTUP_HOME`): toolchains, only without `rust.version` |
| Docker images | `$CACHE_DIRECTORY/docker`: the images your task ran, with testcontainers enabled |

The first build on a worker downloads everything; later builds reuse what is already there.

The Java, Maven, Gradle, Node and Python versions you list in `source` are built into the image, so they are
available on every build without a download. A version the task installs itself (`sdk install`, `nvm install`,
`uv python install`, or a `.sdkmanrc`/`.nvmrc` naming a version that isn't in `source`) is not downloaded again, but
it is unpacked on every build; add it to `source` to skip that too.

The cache grows as your dependencies change. To cap it, set the task param `MAX_CACHE_SIZE_MB`: when a build ends
with the cache larger than that, the whole cache is cleared and the next build starts cold.

### Reading the cache log

A build logs what it moved. There are no lines reporting zero of something, so a first build against empty caches
prints almost nothing here:

```
[cache] restore gradle/modules-2 from=local files=8210
[cache] restore node/npm from=local files=412
```

`from=` is the question worth asking of a slow build:

| Value | Meaning |
| --- | --- |
| `local` | The Concourse task cache already held it. No network call was made - the fast path. |

A key with no line against it had nothing cached anywhere, and whatever it covers is about to be downloaded from
upstream.

The lines are meant to be grepped as well as read. `[cache] <verb> <key> <field>=<value>...` is stable; new fields
get appended rather than changing the ones already there.

### Docker image cache

Docker images that are in your job will be automatically cached. This prevents the image from being downloaded every
time your job runs when using e.g. [testcontainers](https://testcontainers.com/).

## Rootless testcontainers

With `testcontainers.rootless: true`, [podman](https://podman.io/) is used instead of `dockerd`, running as a real
non-root user (`runtime`) instead of root. A `docker` command is still provided (via `podman-docker`) so existing
`docker build`/`docker run` calls and Testcontainers itself keep working unmodified.

You still need `privileged: true` on the task. However, you can run your concourse worker with
`--containerd-privileged-mode=fuse-only` to limit the privileges your tasks run with.
See [Concourse security hardening docs](https://concourse-ci.org/docs/operation/security-hardening/) for more info.

### Worker requirements

**The host must allow unprivileged user namespaces.** Rootless podman creates user namespaces, which on Ubuntu and other
AppArmor kernels is blocked for non-root processes by the `kernel.apparmor_restrict_unprivileged_userns`
sysctl. If your host uses Apparmor you need to disable it or run with a custom profile. To disable:

```
sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
```

If it is still enabled, podman fails to start and the task aborts with podman's own logs.

**The task needs `/dev/net/tun`.** podman's network (pasta) uses it. A privileged task gets it; without it the task aborts
before podman starts.

Note, only Concourse >8.3.0 will work with rootless + fuse-only mode.

### Limitations of rootless containers

**Containers cannot bind ports below 1024 internally.**
**[Ryuk]([https://github.com/testcontainers/moby-ryuk](https://podman-desktop.io/tutorial/testcontainers-with-podman)) doesn't work with rootless podman**

Contributions are welcome! Please follow these steps to contribute:

1. Fork the repository on GitHub.
2. Create a new branch for your feature or bugfix.
3. Make your changes and ensure they are well-tested.
4. Submit a pull request with a clear description of your changes.

If you want an additional version manager, please open an issue.

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.
