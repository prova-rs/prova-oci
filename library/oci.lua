---@meta oci
--- prova-oci: OCI registries over plain HTTP. Editor-only type stub for `require("oci")`; keep it in
--- sync with init.lua's public API.

---@class oci.Ref
---@field registry string     the registry as written (docker.io for Docker Hub)
---@field api_host string     the host the API is asked at (registry-1.docker.io for Docker Hub)
---@field repository string   the repository path (library/ added for a one-segment Docker Hub name)
---@field reference string    the tag or digest (latest when neither is given)

---@class oci.Platform
---@field os string
---@field architecture string
---@field variant? string
---@field digest string        that platform's manifest digest
---@field media_type string

---@class oci.Attestation
---@field digest string
---@field media_type string
---@field reference? string    the image digest the attestation is about

---@class oci.Manifest
---@field status "published"|"missing"
---@field digest? string       Docker-Content-Digest, when published
---@field media_type? string   Content-Type without parameters, when published
---@field platforms? oci.Platform[]        with `platforms` or `platform`
---@field attestations? oci.Attestation[]  with `platforms` or `platform`
---@field platform_digest? string          with `platform`, when it is found

---@class oci.Opts
---@field timeout? string          per-request timeout (default "30s")
---@field scheme? "https"|"http"   http only for a plain-HTTP registry (default https)
---@field platforms? boolean       fetch the body and list platforms and attestations
---@field platform? string         "os/architecture[/variant]": published only with that platform

---@class oci.WaitOpts
---@field timeout? string          give up after this long (default "5m")
---@field every? string            ask this often (default "5s")
---@field message? string          the error when it times out
---@field scheme? "https"|"http"
---@field platform? string          wait for this platform, not only the tag
---@field platforms? boolean

local oci = {}

--- Parse "[host[:port]/]repository[:tag|@digest]". Raises on a malformed reference.
---@param s string
---@return oci.Ref
function oci.ref(s) end

--- Ask the registry for ref's manifest, anonymously, following its Bearer challenge. Missing is a
--- status; any other answer raises.
---@param ref string
---@param opts? oci.Opts
---@return oci.Manifest
function oci.manifest(ref, opts) end

--- Ask until ref is published and return its manifest; anything `manifest` raises raises at once.
---@param ref string
---@param opts? oci.WaitOpts
---@return oci.Manifest
function oci.wait_for(ref, opts) end

--- A prova.remind condition: false while missing, a string with the digest once published.
---@param ref string
---@param opts? oci.Opts
---@return fun(): string|false
function oci.published(ref, opts) end

return oci
