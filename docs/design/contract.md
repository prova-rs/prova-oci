# Contract

This document states what `prova-oci` guarantees to the projects that depend on it. It is the
package's spec.

Each normative statement carries a `<!-- claim: id -->` anchor. A proof in `proofs/` names the claims
it proves with `covers`. `prova attest` fails on a claim that no passing proof covers, and `prova
specs backfill` fails on a proof that no claim backs.

## What is proven where

The package speaks the OCI distribution API over plain HTTP. Most claims are proven against
`http.mock`, a scripted registry that challenges, issues tokens, and answers as a registry would;
those proofs need nothing. Two claims are proven against public registries (GHCR and Docker Hub)
and need the network.

## The namespace

<!-- claim: namespace -->
`require("oci")` returns a table with `ref`, `manifest`, `wait_for` and `published`.

## References

<!-- claim: ref-grammar -->
`ref(s)` parses `[host[:port]/]repository[:tag|@digest]` into `{ registry, api_host, repository,
reference }`. The first path segment is a registry when it contains `.` or `:` or is `localhost`;
otherwise the registry is `docker.io`, whose API host is `registry-1.docker.io`, and a one-segment
Docker Hub repository gets `library/`. Without a tag or digest the reference is `latest`. A malformed
reference (an uppercase or empty repository segment, a bad tag, a malformed digest, both a tag and a
digest) raises before any request is made.

## Asking for a manifest

<!-- claim: anonymous-challenge -->
`manifest(ref)` asks anonymously. When the registry answers 401 with a `Bearer` challenge, it fetches
a token from the challenge's `realm` with its `service` and `scope`, and asks once more with that
token. No registry's token endpoint is built in. A 401 without a `Bearer` challenge raises, saying
credentials aren't supported; a token service that refuses raises, naming the realm. (GHCR refuses
an anonymous token for a repository that is private or doesn't exist, and the two can't be told
apart anonymously.)

<!-- claim: published -->
A manifest the registry has is `{ status = "published", digest, media_type }`: `digest` from
`Docker-Content-Digest`, `media_type` from `Content-Type` without its parameters. The request accepts
OCI indexes and manifests, OCI artifact manifests and Docker manifest lists and v2 manifests, so an
OCI artifact (an `oras` push) is reported with its own media type.

<!-- claim: missing -->
A manifest the registry doesn't have is `{ status = "missing" }`: a 404, or an error answer whose
codes include `MANIFEST_UNKNOWN` or `NAME_UNKNOWN`. Any other answer raises, naming the status, the
reference and the registry's error codes.

<!-- claim: scheme -->
A request is HTTPS unless the caller passes `scheme = "http"`, for a plain-HTTP registry such as a
local one or a mock. Nothing else changes the scheme.

## Waiting

<!-- claim: wait-for -->
`wait_for(ref, { timeout, every, message? })` asks until the manifest is published and returns it.
"Missing" means not yet; anything `manifest` raises (a refused token, a 500, a bad reference) raises
at once, without waiting out the timeout. Past the timeout it raises with `message`.

<!-- claim: remind -->
`published(ref)` is a `prova.remind` condition: `false` while the manifest is missing, and a string
naming the reference and its digest once it is published.

## On public registries

<!-- claim: live-registries -->
Against GHCR and Docker Hub, a published image's manifest is found anonymously through each
registry's own challenge, with its digest, and a tag that was never pushed is missing.
