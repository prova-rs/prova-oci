-- prova-oci: is an image or artifact published in an OCI registry, and wait until it is. Plain HTTP
-- through prova's http module, anonymous: a registry's Bearer challenge is followed wherever it
-- points. docs/design/contract.md is the spec; each claim is proven in proofs/.
--
--   local oci = require("oci")
--   oci.manifest("ghcr.io/acme/app:sha-1234567")       -- { status = "published", digest, media_type }
--   oci.wait_for("ghcr.io/acme/app:sha-1234567", { timeout = "20m", every = "15s" })
--   prova.remind("the image is out", { when = oci.published("ghcr.io/acme/app:v2") }, "…")

local M = {}

local DOCKER_HUB = "docker.io"
local DOCKER_HUB_API = "registry-1.docker.io"
-- Every manifest kind a registry may answer with, OCI artifacts included.
local ACCEPT = table.concat({
	"application/vnd.oci.image.index.v1+json",
	"application/vnd.oci.image.manifest.v1+json",
	"application/vnd.oci.artifact.manifest.v1+json",
	"application/vnd.docker.distribution.manifest.list.v2+json",
	"application/vnd.docker.distribution.manifest.v2+json",
}, ", ")
local OPTS = { timeout = true, scheme = true }
local SCHEMES = { https = true, http = true }

local function fail(msg)
	error("oci: " .. msg, 0)
end

local function valid_segment(s)
	if not s:match("^[a-z0-9][a-z0-9._-]*$") then return false end
	return not s:match("[._-]$") and not s:match("[._-][._-][._-]")
end

--- Parse "[host[:port]/]repo[:tag|@digest]". Returns { registry, api_host, repository, reference }.
function M.ref(s)
	if type(s) ~= "string" or s == "" then fail("a reference is a string like ghcr.io/owner/app:tag") end
	local rest, digest = s:match("^(.-)@(.+)$")
	rest = rest or s
	if digest and not digest:match("^[a-z0-9]+[a-z0-9+._-]*:[%x]+$") then
		fail("bad digest in " .. string.format("%q", s) .. "; a digest is like sha256:<hex>")
	end
	if digest and digest:match("^sha256:") and #digest ~= 71 then
		fail("a sha256 digest has 64 hex characters: " .. string.format("%q", s))
	end
	local registry, path
	local first, after = rest:match("^([^/]+)/(.+)$")
	if first and (first:find("[.:]") or first == "localhost") then
		registry, path = first, after
	else
		registry, path = DOCKER_HUB, rest
	end
	local repository, tag = path:match("^(.-):([^/:]+)$")
	repository = repository or path
	if tag and digest then fail("a reference takes a tag or a digest, not both: " .. string.format("%q", s)) end
	if tag and not tag:match("^[%w_][%w_.-]*$") or (tag and #tag > 128) then
		fail("bad tag in " .. string.format("%q", s))
	end
	if registry == "index.docker.io" then registry = DOCKER_HUB end
	if registry == DOCKER_HUB and not repository:find("/", 1, true) then repository = "library/" .. repository end
	for segment in (repository .. "/"):gmatch("([^/]*)/") do
		if not valid_segment(segment) then
			fail("bad repository " .. string.format("%q", repository) .. " in " .. string.format("%q", s))
		end
	end
	if not registry:match("^[%w.-]+:?%d*$") then fail("bad registry host in " .. string.format("%q", s)) end
	return {
		registry = registry,
		api_host = registry == DOCKER_HUB and DOCKER_HUB_API or registry,
		repository = repository,
		reference = digest or tag or "latest",
	}
end

local function header(res, name)
	return (res.headers or {})[name:lower()]
end

-- `Bearer realm="…",service="…",scope="…"` -> { realm, service, scope }
local function challenge(value)
	if not value or not value:lower():match("^%s*bearer%s") then return nil end
	local params = {}
	for k, v in value:gmatch('(%w+)%s*=%s*"([^"]*)"') do params[k:lower()] = v end
	if not params.realm then return nil end
	return params
end

local function urlencode(s)
	return (s:gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function token(params, r, timeout)
	local query = {}
	if params.service then query[#query + 1] = "service=" .. urlencode(params.service) end
	query[#query + 1] = "scope=" .. urlencode(params.scope or ("repository:" .. r.repository .. ":pull"))
	local url = params.realm .. (params.realm:find("?", 1, true) and "&" or "?") .. table.concat(query, "&")
	local res = http.get(url, { timeout = timeout })
	if res.status ~= 200 then
		fail(string.format("the token service at %s answered %d for %s", params.realm, res.status, r.repository))
	end
	local ok, body = pcall(json.decode, res.body)
	local t = ok and type(body) == "table" and (body.token or body.access_token)
	if not t then fail("the token service at " .. params.realm .. " answered no token") end
	return t
end

local function errors_in(body)
	local ok, decoded = pcall(json.decode, body or "")
	local codes = {}
	if ok and type(decoded) == "table" and type(decoded.errors) == "table" then
		for _, e in ipairs(decoded.errors) do codes[#codes + 1] = tostring(e.code) end
	end
	return codes
end

local MISSING_CODES = { MANIFEST_UNKNOWN = true, NAME_UNKNOWN = true }

--- Ask the registry for ref's manifest. Returns { status = "published", digest, media_type } or
--- { status = "missing" }; any other answer raises, naming the status and the reference.
---@param ref string
---@param opts? { timeout?: string, scheme?: "https"|"http" }
function M.manifest(ref, opts)
	opts = opts or {}
	for k in pairs(opts) do
		if not OPTS[k] then fail(tostring(k) .. " is not a manifest option") end
	end
	local scheme = opts.scheme or "https"
	if not SCHEMES[scheme] then fail("scheme is https or http; got " .. tostring(scheme)) end
	local timeout = opts.timeout or "30s"
	local r = M.ref(ref)
	local url = string.format("%s://%s/v2/%s/manifests/%s", scheme, r.api_host, r.repository, r.reference)
	local headers = { Accept = ACCEPT }

	local function ask(method)
		local res = (method == "HEAD" and http.head or http.get)(url, { headers = headers, timeout = timeout })
		if res.status == 401 then
			local params = challenge(header(res, "www-authenticate"))
			if not params then
				fail(string.format("%s answered 401 for %s without a Bearer challenge; credentials aren't supported", r.registry, ref))
			end
			headers.Authorization = "Bearer " .. token(params, r, timeout)
			res = (method == "HEAD" and http.head or http.get)(url, { headers = headers, timeout = timeout })
		end
		return res
	end

	-- HEAD answers digest and type without a body, and Docker Hub doesn't count it against its pull limit.
	local res = ask("HEAD")
	if res.status == 200 then
		local ctype = header(res, "content-type")
		return {
			status = "published",
			digest = header(res, "docker-content-digest"),
			media_type = ctype and (ctype:match("^([^;]+)") or ctype):gsub("%s+$", ""),
		}
	end
	if res.status == 404 then return { status = "missing" } end
	-- Anything else: GET once to read the registry's error codes, which some registries use for "unknown".
	local got = ask("GET")
	if got.status == 200 then
		local ctype = header(got, "content-type")
		return { status = "published", digest = header(got, "docker-content-digest"),
			media_type = ctype and (ctype:match("^([^;]+)") or ctype):gsub("%s+$", "") }
	end
	if got.status == 404 then return { status = "missing" } end
	local codes = errors_in(got.body)
	for _, c in ipairs(codes) do
		if MISSING_CODES[c] then return { status = "missing" } end
	end
	fail(string.format("%s answered %d for %s%s", r.registry, got.status, ref,
		#codes > 0 and (" (" .. table.concat(codes, ", ") .. ")") or ""))
end

--- Wait until ref is published and return its manifest. "Missing" is not yet; anything that raises
--- in `manifest` (a 401 without a challenge, a 500, a bad reference) raises at once.
---@param ref string
---@param opts? { timeout?: string, every?: string, message?: string, scheme?: "https"|"http" }
function M.wait_for(ref, opts)
	opts = opts or {}
	local fatal, found
	prova.retry(function()
		local ok, m = pcall(M.manifest, ref, { scheme = opts.scheme })
		if not ok then fatal = m; return true end
		if m.status == "published" then found = m; return true end
		return false
	end, { timeout = opts.timeout or "5m", every = opts.every or "5s",
		message = opts.message or (ref .. " was not published in time") })
	if fatal then error(fatal, 0) end
	return found
end

--- A `prova.remind` condition: due once ref is published, saying its digest.
---@param ref string
---@param opts? { scheme?: "https"|"http" }
---@return fun(): string|false
function M.published(ref, opts)
	return function()
		local m = M.manifest(ref, opts)
		if m.status ~= "published" then return false end
		return ref .. " is published as " .. tostring(m.digest)
	end
end

return M
