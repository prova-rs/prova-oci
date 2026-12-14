# prova-oci

A package for [Prova](https://github.com/prova-rs/prova): ask an OCI registry whether an image or
artifact is published, and wait until it is. It speaks the OCI distribution API over plain HTTP,
through prova's `http` module, with no native code, Docker or registry client.

## Use it

Declare it in your project's `prova.toml` (prova 0.30.18 or later):

```toml
[dependencies]
oci = { git = "https://github.com/prova-rs/prova-oci", tag = "v1" }
```

Then, in a proof:

```lua
local oci = require("oci")

prova.test("CI published the image for this commit", { requires = { "network" }, timeout = "25m" }, function(t)
  local image = "ghcr.io/acme/app:sha-" .. os.getenv("HEAD7")
  local m = oci.wait_for(image, { timeout = "20m", every = "15s" })
  t:expect(m.media_type):equals("application/vnd.oci.image.index.v1+json")
end)
```

Or as a reminder that goes due once something lands:

```lua
prova.remind("the v2 image is out", { requires = { "network" }, when = oci.published("ghcr.io/acme/app:v2") },
  "move the pin to v2, then delete this reminder")
```

## API

- `oci.ref(s)` parses `[host[:port]/]repository[:tag|@digest]` into `{ registry, api_host,
  repository, reference }`. Without a host, the registry is Docker Hub (`docker.io`, asked at
  `registry-1.docker.io`), and a one-segment name gets `library/`. Without a tag or digest, the
  reference is `latest`. A malformed reference raises before any request.
- `oci.manifest(ref, { timeout?, scheme? })` returns `{ status = "published", digest, media_type }`
  or `{ status = "missing" }`.
  - It asks anonymously. On a 401 it follows the registry's own `Bearer` challenge (realm, service,
    scope), so GHCR, Docker Hub, ECR Public, quay and any Distribution registry work.
  - It accepts OCI indexes and manifests, OCI artifact manifests (`oras` pushes) and Docker manifest
    lists and v2 manifests, and reports the media type the registry answered.
  - A 404, `MANIFEST_UNKNOWN` or `NAME_UNKNOWN` is missing. Anything else raises, naming the status.
  - `scheme = "http"` is for a plain-HTTP registry, such as a local one or a mock.
- `oci.wait_for(ref, { timeout, every, message? })` asks until the manifest is published and returns
  it. Missing means not yet. Anything that raises (a refused token, a 500, a bad reference) raises at
  once, so a broken registry doesn't wait out the timeout.
- `oci.published(ref)` is a `prova.remind` condition: `false` while missing, and a string naming the
  reference and digest once it's published.

## Limits

- **Anonymous only.** Credentials aren't supported yet. A registry that answers 401 without a
  `Bearer` challenge raises, saying so.
- **Private and nonexistent repositories look the same.** GHCR refuses an anonymous token for both,
  so `manifest` raises rather than reporting either one as missing. A tag that hasn't been pushed to
  a public repository is missing.
- **Docker Hub's limits.** `manifest` asks with HEAD, which Docker Hub doesn't count against its
  anonymous pull limit. Only an unusual answer falls back to one GET.

## Design

The package's contract lives in [`docs/design/contract.md`](docs/design/contract.md), declared as
Prova's spec source in `prova.toml`. Each normative statement there carries a `<!-- claim: id -->`
anchor, and each proof in `proofs/` names the claims it proves with `covers`.

Most claims are proven against `http.mock`, a scripted registry that challenges, issues tokens and
answers per tag. Those proofs need nothing. The `live-registries` claim is proven against public
images on GHCR and Docker Hub, and needs the network.

## Develop

```bash
prova                        # run proofs/ (the live tier skips without the network)
prova package lint init.lua  # check the namespacing grammar
prova attest                 # every claim proven
prova specs backfill         # every proof backed by a claim
```

The **Test** workflow runs the self-test on every push. The **Release** workflow (dispatched
manually) tags the next version, so consumers can pin `prova-rs/prova-oci@vX.Y.Z`.

MIT licensed.
