-- Self-test for prova-oci's platforms, scripted tier: a registry stood up with http.mock that serves
-- an OCI index with an attestation, a Docker manifest list with an arm/v7 variant, a single image
-- whose platform is in its config blob, an artifact with an empty config, and an index that gains a
-- platform after a while. Every manifest and blob needs `Bearer tok`.
-- docs/design/contract.md, "Platforms".

local oci = require("oci")
local C = "docs/design/contract.md#"

local INDEX = "application/vnd.oci.image.index.v1+json"
local LIST = "application/vnd.docker.distribution.manifest.list.v2+json"
local IMAGE = "application/vnd.oci.image.manifest.v1+json"
local DOCKER_IMAGE = "application/vnd.docker.distribution.manifest.v2+json"
local CONFIG = "application/vnd.oci.image.config.v1+json"
local function d(n) return "sha256:" .. string.rep(string.format("%02x", n), 32) end

local function index_of(entries, media_type)
	return { schemaVersion = 2, mediaType = media_type or INDEX, manifests = entries }
end
local AMD64 = { mediaType = IMAGE, digest = d(1), size = 1, platform = { os = "linux", architecture = "amd64" } }
local ARM64 = { mediaType = IMAGE, digest = d(2), size = 1, platform = { os = "linux", architecture = "arm64", variant = "v8" } }
local ATTESTATION = { mediaType = IMAGE, digest = d(9), size = 1, platform = { os = "unknown", architecture = "unknown" },
	annotations = { ["vnd.docker.reference.type"] = "attestation-manifest", ["vnd.docker.reference.digest"] = d(1) } }

local BODIES = {
	multi = { INDEX, index_of({ AMD64, ARM64, ATTESTATION }) },
	list = { LIST, index_of({
		{ mediaType = DOCKER_IMAGE, digest = d(3), size = 1, platform = { os = "linux", architecture = "arm", variant = "v7" } },
		{ mediaType = DOCKER_IMAGE, digest = d(4), size = 1, platform = { os = "linux", architecture = "amd64" } },
	}, LIST) },
	single = { IMAGE, { schemaVersion = 2, mediaType = IMAGE, config = { mediaType = CONFIG, digest = d(5), size = 1 }, layers = {} } },
	artifact = { IMAGE, { schemaVersion = 2, mediaType = IMAGE, artifactType = "application/vnd.acme.payload",
		config = { mediaType = "application/vnd.oci.empty.v1+json", digest = d(6), size = 2 }, layers = {} } },
}
local BLOBS = { [d(5)] = { os = "linux", architecture = "arm64", variant = "v8", rootfs = { type = "layers" } } }

local function registry(t)
	local m = http.mock(t)
	local state = { gets = {} }
	m:on{ path_matches = "^/" }:reply(function(req)
		if req.path == "/token" then return { status = 200, json = { token = "tok" } } end
		if req.headers["authorization"] ~= "Bearer tok" then
			return { status = 401, headers = { ["WWW-Authenticate"] = string.format('Bearer realm="%s/token",service="mock"', m.url) } }
		end
		local blob = req.path:match("^/v2/acme/app/blobs/(.+)$")
		if blob then
			if not BLOBS[blob] then return { status = 404 } end
			return { status = 200, headers = { ["Content-Type"] = CONFIG }, body = json.encode(BLOBS[blob]) }
		end
		local tag = req.path:match("^/v2/acme/app/manifests/(.+)$")
		local entry = BODIES[tag]
		if tag == "growing" then
			state.gets.growing = (state.gets.growing or 0) + (req.method == "GET" and 1 or 0)
			entry = { INDEX, index_of(state.gets.growing <= 2 and { AMD64 } or { AMD64, ARM64 }) }
		end
		if not entry then return { status = 404 } end
		local headers = { ["Content-Type"] = entry[1], ["Docker-Content-Digest"] = d(100 + #tag) }
		if req.method == "HEAD" then return { status = 200, headers = headers } end
		return { status = 200, headers = headers, body = json.encode(entry[2]) }
	end)
	return m, "127.0.0.1:" .. m.port
end

local function plat(p)
	return p.os .. "/" .. p.architecture .. (p.variant and ("/" .. p.variant) or "")
end

prova.test("an index's platforms are listed, and its attestation is kept apart", { covers = { C .. "platforms-index" } }, function(t)
	local _, host = registry(t)
	local m = oci.manifest(host .. "/acme/app:multi", { scheme = "http", platforms = true })
	t:expect(m.status):equals("published")
	t:expect(#m.platforms, "platforms"):equals(2)
	t:expect(plat(m.platforms[1])):equals("linux/amd64")
	t:expect(m.platforms[1].digest):equals(d(1))
	t:expect(m.platforms[1].media_type):equals(IMAGE)
	t:expect(plat(m.platforms[2])):equals("linux/arm64/v8")
	t:expect(#m.attestations, "attestations"):equals(1)
	t:expect(m.attestations[1].digest):equals(d(9))
	t:expect(m.attestations[1].reference):equals(d(1))
	for _, p in ipairs(m.platforms) do t:expect(p.os, "no attestation among platforms"):never():equals("unknown") end
end)

prova.test("a Docker manifest list's platforms carry their variants", { covers = C .. "platforms-index" }, function(t)
	local _, host = registry(t)
	local m = oci.manifest(host .. "/acme/app:list", { scheme = "http", platforms = true })
	t:expect(m.media_type):equals(LIST)
	t:expect(plat(m.platforms[1])):equals("linux/arm/v7")
	t:expect(m.platforms[1].media_type):equals(DOCKER_IMAGE)
	t:expect(plat(m.platforms[2])):equals("linux/amd64")
end)

prova.test("a single image's platform comes from its config blob, fetched with the same token", { covers = C .. "platforms-single" }, function(t)
	local mock, host = registry(t)
	local m = oci.manifest(host .. "/acme/app:single", { scheme = "http", platforms = true })
	t:expect(#m.platforms):equals(1)
	t:expect(plat(m.platforms[1])):equals("linux/arm64/v8")
	t:expect(m.platforms[1].digest, "the manifest's own digest"):equals(m.digest)
	t:expect(m.platforms[1].media_type):equals(IMAGE)
	local blobs = mock:received({ path = "/v2/acme/app/blobs/" .. d(5) })
	t:expect(#blobs, "config blob requests"):equals(1)
	t:expect(blobs[1].headers["authorization"]):equals("Bearer tok")
	t:expect(#mock:received({ path = "/token" }), "tokens fetched"):equals(1)
end)

prova.test("an artifact whose config isn't an image config has no platforms", { covers = C .. "platforms-single" }, function(t)
	local mock, host = registry(t)
	local m = oci.manifest(host .. "/acme/app:artifact", { scheme = "http", platforms = true })
	t:expect(m.status):equals("published")
	t:expect(#m.platforms):equals(0)
	t:expect(#mock:received({ path = "/v2/acme/app/blobs/" .. d(6) }), "no blob fetched"):equals(0)
end)

prova.test("platform gates published, matches variants, and names the platform's digest", { covers = C .. "platform-filter" }, function(t)
	local _, host = registry(t)
	local ref = host .. "/acme/app:multi"
	local arm = oci.manifest(ref, { scheme = "http", platform = "linux/arm64" })
	t:expect(arm.status, "no variant asked, any variant matches"):equals("published")
	t:expect(arm.platform_digest):equals(d(2))
	t:expect(arm.digest, "the index digest beside it"):equals(d(105))
	t:expect(oci.manifest(ref, { scheme = "http", platform = "linux/arm64/v8" }).platform_digest):equals(d(2))
	t:expect(oci.manifest(ref, { scheme = "http", platform = "linux/arm64/v7" }).status, "a variant it lacks"):equals("missing")
	t:expect(oci.manifest(ref, { scheme = "http", platform = "linux/s390x" }).status, "a platform it lacks"):equals("missing")
	t:expect(oci.manifest(host .. "/acme/app:list", { scheme = "http", platform = "linux/arm/v7" }).platform_digest):equals(d(3))
	t:expect(oci.manifest(host .. "/acme/app:list", { scheme = "http", platform = "linux/arm/v6" }).status):equals("missing")
	t:expect(oci.manifest(host .. "/acme/app:single", { scheme = "http", platform = "linux/arm64" }).platform_digest):equals(d(105 + 1))
end)

prova.test("wait_for and published wait for the platform, not only the tag", { covers = C .. "platform-filter" }, function(t)
	local _, host = registry(t)
	local ref = host .. "/acme/app:growing"
	local due = oci.published(ref, { scheme = "http", platform = "linux/arm64" })
	t:expect(due(), "the tag is there, arm64 isn't yet"):is_false()
	local m = oci.wait_for(ref, { scheme = "http", platform = "linux/arm64", timeout = "10s", every = "100ms" })
	t:expect(m.platform_digest):equals(d(2))
	local said = due()
	t:expect(said):contains("linux/arm64")
	t:expect(said):contains(d(2))
end)

prova.test("a malformed platform raises before any request", { covers = C .. "platform-syntax" }, function(t)
	local mock, host = registry(t)
	for _, bad in ipairs({ "linux", "Linux/amd64", "linux/amd64/v8/x", "linux//amd64", "linux/amd64 ", 42 }) do
		local ok, err = pcall(oci.manifest, host .. "/acme/app:multi", { scheme = "http", platform = bad })
		t:expect(ok, tostring(bad)):is_false()
		t:expect(tostring(err), tostring(bad)):contains("platform")
	end
	t:expect(#mock:received(), "requests made"):equals(0)
end)

prova.test("without platforms the check is HEAD only: no body, no blob", { covers = C .. "head-only" }, function(t)
	local mock, host = registry(t)
	for _, tag in ipairs({ "multi", "single", "artifact" }) do
		t:expect(oci.manifest(host .. "/acme/app:" .. tag, { scheme = "http" }).status, tag):equals("published")
	end
	for _, r in ipairs(mock:received()) do
		if r.path ~= "/token" then
			t:expect(r.method, r.path):equals("HEAD")
		end
	end
end)
