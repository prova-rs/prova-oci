---@meta oci
--- prova-oci: OCI registries over plain HTTP. Editor-only type stub for `require("oci")`; keep it in
--- sync with init.lua's public API.

---@class oci.Ref
---@field registry string     the registry as written (docker.io for Docker Hub)
---@field api_host string     the host the API is asked at (registry-1.docker.io for Docker Hub)
---@field repository string   the repository path (library/ added for a one-segment Docker Hub name)
---@field reference string    the tag or digest (latest when neither is given)

---@class oci.Manifest
---@field status "published"|"missing"
---@field digest? string       Docker-Content-Digest, when published
---@field media_type? string   Content-Type without parameters, when published

---@class oci.Opts
---@field timeout? string          per-request timeout (default "30s")
---@field scheme? "https"|"http"   http only for a plain-HTTP registry (default https)

---@class oci.WaitOpts
---@field timeout? string          give up after this long (default "5m")
---@field every? string            ask this often (default "5s")
---@field message? string          the error when it times out
---@field scheme? "https"|"http"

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
