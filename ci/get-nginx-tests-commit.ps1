<#
.SYNOPSIS
    Returns the nginx-tests commit to test an NGINX or NGINX Plus build with.

.DESCRIPTION
    nginx-tests adds tests for new behavior, and an older NGINX does not
    always pass them, so each NGINX version range has a commit it passes.

    An NGINX Plus release can carry behavior from a newer open source NGINX
    than the one it is based on. At the commit chosen by NGINX version, NGINX
    Plus 37.3.1 failed tests in grpc.t and h2_priority.t, and 37.0.9 one in
    stream_ssl_preread_protocol.t, tests that later commits change. So an
    NGINX Plus release listed here is tested with a commit of its own. A
    newer NGINX Plus release takes the commit of the newest release listed
    before it.

.PARAMETER NginxVersion
    The open source NGINX version, such as 1.29.8.

.PARAMETER NginxPlusVersion
    The NGINX Plus release, such as 36 or 37.3.1, when the build is tested
    against NGINX Plus.
#>
param(
    [Parameter(Mandatory)][string]$NginxVersion,
    [string]$NginxPlusVersion
)
$ErrorActionPreference = "Stop"

# The NGINX Plus releases with a commit of their own, oldest first.
#
# 37: cf2b5bf5 "Tests: fixed malformed extension in
# stream_ssl_preread_protocols.t" is the first commit with all three of
# f519ff3c (grpc.t expects :authority from a Host set by grpc_set_header,
# from NGINX 1.31.4), c784317e (h2_priority.t skips the RFC 7540 priority
# tests when SETTINGS_NO_RFC7540_PRIORITIES is advertised) and cf2b5bf5
# itself (stream_ssl_preread_protocol.t sends a well-formed
# supported_versions extension).
$plusCommits = @(
    @{ Release = 37; Commit = 'cf2b5bf5f98f578a0a3da13c8c507c996f5f74fe' }
)

if ($NginxPlusVersion) {
    $release = [int]($NginxPlusVersion -split '\.')[0]
    $plus = $plusCommits | Where-Object { $_.Release -le $release } |
        Select-Object -Last 1
    if ($plus) {
        return $plus.Commit
    }
}

$version = [version]$NginxVersion
if ($version -le [version]"1.19.5") {
    return "6bf30e564c06b404876f0bd44ace8431b3541f24"
}
if ($version -le [version]"1.23.2") {
    return "3356f91a3fdae372d0946e4c89a9413f558c8017"
}
return "d87ee27450e662f2942fe9653391ed3351d91ca4" # NGINX Plus R36 passes it
