# API Specific CI Approach

For the general CI Approach, see [common-ci](https://github.com/51degrees/common-ci).

The following secrets are required:
* `CI_ACCESS_TOKEN` - an organization secret that only CI uses, so it has no `_51DEGREES_` prefix. GitHub [access token](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens#about-personal-access-tokens) for cloning repos, creating PRs, etc.
    * Example: `github_pat_l0ng_r4nd0m_s7r1ng`
  
The following secrets are required to run tests:
* `_51DEGREES_LICENSE_KEY` - [license key](https://51degrees.com/pricing?utm_source=github&utm_medium=readme&utm_campaign=51degrees-nginx&utm_content=ci-readme.md&utm_term=api-specific-ci-approach) for downloading assets (the TAC data file and the Enterprise IP intelligence data file)
    * Example: `V3RYL0NGR4ND0M57R1NG`

The [examples against published packages](../.github/workflows/examples-published.yml) workflow runs common-ci's fetch-assets action itself, so it reads one more secret:
* `CACHE_ENCRYPTION_KEY` - an organization secret that only CI uses, which decrypts the licensed data files in common-ci's shared copy of the data files.

The following secrets are required to run the full set of tests against NGINX Plus. `setup-environment.ps1` reads each from the environment variable of the same name:
* `NGINX_PLUS_KEY` - Signing key used for installing NGINX Plus
* `NGINX_PLUS_CERT` - NGINX Plus certificate
* `NGINX_PLUS_JWT_TOKEN` - NGINX Plus license token

The [README](../README.md#names) lists the other names this repository reads. `names.Tests.ps1` checks that every name starts `_51DEGREES_`, except the names other tools define and the three NGINX Plus secrets above, which only CI uses and only the CI scripts may read. It also lets a workflow give `CACHE_ENCRYPTION_KEY` to common-ci's fetch-assets action, which decrypts the licensed data files with it. `run-unit-tests.ps1` runs it.

common-ci's export step puts a secret in the environment only when its name starts `_51DEGREES_`, common-ci's own list names it, or this repository's [`ci-secrets.psd1`](ci-secrets.psd1) lists it under `Scripts`. That file lists the three NGINX Plus secrets, so they reach `setup-environment.ps1` in the jobs that build and test, and no job that publishes.

### Differences
- There are no packages produced by this repository, so the only output from the `Nightly Publish Main` workflow is a new tag and release.
- The package update step does not update dependencies from a package manager in the same way as other repos. Instead it checks the supported versions on the [NGINX Plus Releases](https://docs.nginx.com/nginx/releases/) page, and uses that to update `options.json` to ensure they are tested. It also reads the newest open source NGINX from the [nginx.org download list](https://nginx.org/en/download.html) for the performance configurations, using `get-newest-nginx.ps1`. That is the higher of the mainline and stable versions. If nginx.org cannot be read, the performance configurations keep the version they have.
- The configuration that installs NGINX Plus for the full test suite, the one with `FullTests` set, runs on `ubuntu-24.04`, as do the IP intelligence package configuration and the two performance configurations, and every other on `ubuntu-latest`. `FullTests` runs NGINX's own test suite against the newest NGINX Plus release that passes the pinned nginx-tests suite, which is NGINX Plus R36. The current NGINX Plus 37 releases differ from the pinned suite in NGINX's own HTTP/2, gRPC and TLS tests, so they are built, packaged and run against the module's own tests but not the full suite. Pinning nginx-tests to match each NGINX Plus release is a follow-up. NGINX publishes NGINX Plus R36 and earlier for Ubuntu 24.04 but not for Ubuntu 26.04, which `ubuntu-latest` now is. Ubuntu 26.04 support came with NGINX Plus PLS.37, whose releases `update-packages.ps1` does not read.
- As Windows is not supported, the scripts here can be a little less strict with implementation. e.g. using `cp` rather than `Copy-Item` as we know we're in a Linux environment.
- The performance test configurations in `options.json` use stable names with no NGINX version, `ubuntu-latest_Performance` for device detection and `ubuntu-latest_Performance_IPI` for IP intelligence. The performance graphs published to the gh-images branch are named after the configuration, and the graph URLs are referenced from the [nightly benchmarks page](https://github.com/51Degrees/documentation/blob/main/src/productsummaries/nightlybenchmarks.md) of the documentation. So the names carry no NGINX version, and a change to a name needs the same change to that page, merged at the same time, because each run publishes only the graphs of the configurations that run the performance tests. Each configuration runs only its own engine's performance test, selected by the `_IPI` name suffix in `run-performance-tests.ps1`. Both run the newest open source NGINX on nginx.org, on the same image, and measure the Enterprise data files, `TAC-HashV41.hash` for device detection and `51Degrees-EnterpriseIpiV41.ipi` for IP intelligence, which `fetch-assets.ps1` links into `cxx/data`.

- The packages are the zips on each GitHub release, one for each entry in `options.json` with `PackageRequirement` set, named `package_<Name>.zip` and built for that entry's `NginxVersion`. Each holds both modules, `ngx_http_51D_module.so` and `ngx_http_51D_ipi_module.so`. The [examples against published packages](../.github/workflows/examples-published.yml) workflow runs the example tests from the latest release's tag against each of that release's zips, in the official NGINX image of the version the zip is built for, using `test-examples-against-published.ps1`. It runs each morning, by hand, and on a pull request that changes it.

### Build Options

The additional build options for this repo are:
| Option | Type | Default | Purpose |
| ------ | --------- | ---- | ------- |
| `NginxVersion` | string | `1.21.3` | The version of the opensource NGINX code to use for building and testing. |
| `MemCheck` | bool | `false` | If true the binaries are built in Debug, with memory checks enabled. |
| `BuildMethod` | string | `dynamic` | Can be either `static` or `dynamic` to determine how the nginx module is built |
| `FullTests` | bool | `false` | If true, then the full NGINX test suite is run. This is set to true for the newest NGINX Plus release that passes the pinned nginx-tests suite. |

`select-options.ps1` chooses what a pull request runs. Every entry runs, and
the full NGINX test suite only for a change in more than its comments outside
the examples. Performance runs only when `rc` itself or the release pull
request is built, which `.github/workflows/release-pull-request.yml` does on
every entry.

## Prerequisites

In addition to the [common prerequisites](https://github.com/51Degrees/common-ci#prerequisites), the following environment variables are required:
- `_51DEGREES_LICENSE_KEY` - License key to download a data file for testing
- `NGINX_PLUS_KEY` - Signing key used for installing NGINX Plus
- `NGINX_PLUS_CERT` - NGINX Plus certificate
- `NGINX_PLUS_JWT_TOKEN` - NGINX Plus license token
