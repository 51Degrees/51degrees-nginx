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
- The package update step does not update dependencies from a package manager in the same way as other repos. Instead it reads the supported versions from the HTML of the [NGINX Plus Releases](https://docs.nginx.com/nginx/releases/) page, and uses that to update `options.json` to ensure they are tested. `get-nginx-plus-releases.ps1` reads the page: the R releases in its table of supported releases, R36 and earlier, and of the PLS releases the newest LTS patch release of each and the newest Continuous Release (CR), the only CR that is supported. A PLS release's `NginxPlusVersion` is its first three numbers, such as `37.3.2` for PLS.37.3.2.1, which the NGINX Plus package version starts with. The script fails, rather than leave a release out, when a release heading or a row of the table of supported releases cannot be read, the table is empty, or missing while its section names an R release, a release names no open source NGINX version, or the newest LTS or CR release it reads is not the current version the page names. It reads the table under the page's "Other supported releases" heading, not the end-of-life table. The page is read rather than its source in the nginx/documentation repository, which can be behind it: on December 24, 2026 the repository named PLS.37.3.1.1 CR while the page named PLS.37.3.2.1 CR, released on December 9. It also reads the newest open source NGINX from the [nginx.org download list](https://nginx.org/en/download.html) for the performance configurations, using `get-newest-nginx.ps1`. That is the higher of the mainline and stable versions. If nginx.org cannot be read, the performance configurations keep the version they have.
- The configurations that install NGINX Plus for the full test suite, the ones with `FullTests` set, run on `ubuntu-24.04`, as do the IP intelligence configuration and the two performance configurations. The R33 to R35 configurations and the memory-check configurations run on `ubuntu-latest`. `FullTests` runs NGINX's own test suite against the latest release, configuration `ubuntu-latest`, which is NGINX Plus R36, and against each current PLS release, the newest LTS patch release and the newest CR, each in a configuration named after the open source NGINX it is based on, such as `ubuntu-latest_Nginx1.31.8`. When no R release is supported, the newest LTS release becomes the latest. R33 to R35 are built, packaged and run against the module's own tests. NGINX publishes NGINX Plus R36 and earlier for Ubuntu 24.04 but not for Ubuntu 26.04, which `ubuntu-latest` now is, and a module built on Ubuntu 24.04 loads where each supported NGINX Plus release runs.
- Each binary runs NGINX's tests at the nginx-tests commit that `get-nginx-tests-commit.ps1` chooses for it. `setup-environment.ps1` checks out the one for the open source NGINX, which is chosen by version: `6bf30e56` up to 1.19.5, `3356f91a` up to 1.23.2, `d87ee274` up to 1.31.3, and `25320bf` from 1.31.4 on. After the full run with that binary, `run-unit-tests.ps1` checks out the one for NGINX Plus. An NGINX Plus release the script lists has a commit of its own, a newer release takes the newest listed, and an older one takes the commit of its NGINX version. At `d87ee274`, NGINX Plus 37.3.1 failed `grpc.t` and `h2_priority.t`, and 37.0.9 failed `stream_ssl_preread_protocol.t`, where R36 passes, so PLS.37 runs `cf2b5bf5`, the first commit with the changes to all three: `f519ff3c` (grpc.t, the Host set by `grpc_set_header` sent as `:authority`), `c784317e` (h2_priority.t skips the RFC 7540 priority tests when the server advertises `SETTINGS_NO_RFC7540_PRIORITIES`) and `cf2b5bf5` itself (stream_ssl_preread_protocol.t, a well-formed `supported_versions` extension). The same checkout supplies `Test::Nginx` to the module's own tests, and the full suite runs against the open source NGINX build as well as NGINX Plus.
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
| `FullTests` | bool | `false` | If true, then the full NGINX test suite is run, against open source NGINX and against NGINX Plus. This is set to true for NGINX Plus R36 and each current PLS release. |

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
