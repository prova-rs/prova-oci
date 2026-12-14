-- Self-test for prova-oci, scripted tier: a registry stood up with http.mock that challenges, issues
-- tokens and answers per tag as a registry would. It needs nothing but this process.
-- docs/design/contract.md, "What is proven where".

local oci = require("oci")
local C = "docs/design/contract.md#"
local DIGEST = "sha256:" .. string.rep("ab", 32)
local INDEX = "application/vnd.oci.image.index.v1+json"
local ARTIFACT = "application/vnd.oci.artifact.manifest.v1+json"

-- A fake registry. Every manifest request needs `Bearer tok`; without it the answer is a 401 with a
-- Bearer challenge pointing at /token. Tags script the answers; `later` turns up after two asks.
local function registry(t)
	local m = http.mock(t)
	local state = { asks = {}, tokens = 0 }
	local host = "127.0.0.1:" .. m.port
	local function challenge()
		return string.format('Bearer realm="%s/token",service="mock-registry",scope="repository:acme/app:pull"', m.url)
	end
	m:on{ path_matches = "^/" }:reply(function(req)
		if req.path == "/token" then
			if req.query.service ~= "mock-registry" or req.query.scope ~= "repository:acme/app:pull" then
				return { status = 400, json = { error = "wrong service or scope" } }
			end
			state.tokens = state.tokens + 1
			return { status = 200, json = { token = "tok" } }
		end
		if req.path == "/refusing-token" then return { status = 403, json = { errors = { { code = "DENIED" } } } } end
		local repo, tag = req.path:match("^/v2/(.+)/manifests/([^/]+)$")
		if not repo then return { status = 404 } end
		if tag == "basic" then
			return { status = 401, headers = { ["WWW-Authenticate"] = 'Basic realm="mock"' } }
		end
		if tag == "refused" and req.headers["authorization"] == nil then
			return { status = 401, headers = { ["WWW-Authenticate"] = string.format('Bearer realm="%s/refusing-token",service="mock-registry"', m.url) } }
		end
		if req.headers["authorization"] ~= "Bearer tok" then
			return { status = 401, headers = { ["WWW-Authenticate"] = challenge() } }
		end
		state.asks[tag] = (state.asks[tag] or 0) + 1
		if tag == "v1" then
			return { status = 200, headers = { ["Docker-Content-Digest"] = DIGEST, ["Content-Type"] = INDEX .. "; charset=utf-8" } }
		elseif tag == "artifact" then
			return { status = 200, headers = { ["Docker-Content-Digest"] = DIGEST, ["Content-Type"] = ARTIFACT } }
		elseif tag == "later" then
			if state.asks[tag] <= 2 then return { status = 404 } end
			return { status = 200, headers = { ["Docker-Content-Digest"] = DIGEST, ["Content-Type"] = INDEX } }
		elseif tag == "unknown-code" then
			return { status = 400, json = { errors = { { code = "MANIFEST_UNKNOWN", message = "manifest unknown" } } } }
		elseif tag == "broken" then
			return { status = 500, json = { errors = { { code = "UNKNOWN", message = "boom" } } } }
		end
		return { status = 404, json = { errors = { { code = "MANIFEST_UNKNOWN" } } } }
	end)
	return m, host, state
end

local function manifest_asks(m)
	local n = 0
	for _, r in ipairs(m:received()) do
		if r.path:match("/manifests/") then n = n + 1 end
	end
	return n
end

prova.test("the namespace carries ref, manifest, wait_for and published", { covers = C .. "namespace" }, function(t)
	for _, name in ipairs({ "ref", "manifest", "wait_for", "published" }) do
		t:expect(type(oci[name]), name):equals("function")
	end
end)

prova.test("references parse to registry, API host, repository and reference", { covers = C .. "ref-grammar" }, function(t)
	local digest = "sha256:" .. string.rep("0f", 32)
	for input, want in pairs({
		["alpine"] = { "docker.io", "registry-1.docker.io", "library/alpine", "latest" },
		["alpine:3.20"] = { "docker.io", "registry-1.docker.io", "library/alpine", "3.20" },
		["acme/app:v1"] = { "docker.io", "registry-1.docker.io", "acme/app", "v1" },
		["index.docker.io/acme/app"] = { "docker.io", "registry-1.docker.io", "acme/app", "latest" },
		["ghcr.io/acme/team/app:sha-1234567-host"] = { "ghcr.io", "ghcr.io", "acme/team/app", "sha-1234567-host" },
		["localhost:5000/app@" .. digest] = { "localhost:5000", "localhost:5000", "app", digest },
		["127.0.0.1:5000/a/b:t"] = { "127.0.0.1:5000", "127.0.0.1:5000", "a/b", "t" },
		["public.ecr.aws/docker/library/alpine:3"] = { "public.ecr.aws", "public.ecr.aws", "docker/library/alpine", "3" },
	}) do
		local r = oci.ref(input)
		t:expect(r.registry, input):equals(want[1])
		t:expect(r.api_host, input):equals(want[2])
		t:expect(r.repository, input):equals(want[3])
		t:expect(r.reference, input):equals(want[4])
	end
	local m, host = registry(t)
	for _, bad in ipairs({ "", "Acme/App", "ghcr.io//app", "app:bad tag", "app@sha256:abc",
		"app:v1@" .. digest, host .. "/Acme:v1" }) do
		local ok = pcall(oci.manifest, bad, { scheme = "http" })
		t:expect(ok, string.format("%q", bad)):is_false()
	end
	t:expect(#m:received(), "requests made for malformed references"):equals(0)
end)

prova.test("a Bearer challenge is followed wherever it points, and answered once", { covers = C .. "anonymous-challenge" }, function(t)
	local m, host, state = registry(t)
	local got = oci.manifest(host .. "/acme/app:v1", { scheme = "http" })
	t:expect(got.status):equals("published")
	t:expect(state.tokens, "tokens fetched"):equals(1)
	local tokens = m:received({ path = "/token" })
	t:expect(#tokens):equals(1)
	t:expect(tokens[1].query.service):equals("mock-registry")
	t:expect(tokens[1].query.scope):equals("repository:acme/app:pull")
	for _, tag in ipairs({ "basic", "refused" }) do
		local ok, err = pcall(oci.manifest, host .. "/acme/app:" .. tag, { scheme = "http" })
		t:expect(ok, tag):is_false()
		t:expect(tostring(err), tag):contains(tag == "basic" and "credentials" or "refusing-token")
	end
end)

prova.test("a published manifest reports its digest and media type, an OCI artifact's included", { covers = C .. "published" }, function(t)
	local m, host = registry(t)
	local got = oci.manifest(host .. "/acme/app:v1", { scheme = "http" })
	t:expect(got.digest):equals(DIGEST)
	t:expect(got.media_type, "parameters dropped"):equals(INDEX)
	t:expect(oci.manifest(host .. "/acme/app:artifact", { scheme = "http" }).media_type):equals(ARTIFACT)
	local accept = m:received({ path = "/v2/acme/app/manifests/v1" })[1].headers["accept"]
	for _, mt in ipairs({ INDEX, "application/vnd.oci.image.manifest.v1+json", ARTIFACT,
		"application/vnd.docker.distribution.manifest.list.v2+json", "application/vnd.docker.distribution.manifest.v2+json" }) do
		t:expect(accept, "Accept"):contains(mt)
	end
end)

prova.test("a 404 or an unknown-manifest code is missing, and anything else raises", { covers = C .. "missing" }, function(t)
	local _, host = registry(t)
	t:expect(oci.manifest(host .. "/acme/app:never", { scheme = "http" }).status):equals("missing")
	t:expect(oci.manifest(host .. "/acme/app:unknown-code", { scheme = "http" }).status):equals("missing")
	local ok, err = pcall(oci.manifest, host .. "/acme/app:broken", { scheme = "http" })
	t:expect(ok):is_false()
	t:expect(tostring(err)):contains("500")
	t:expect(tostring(err)):contains("acme/app:broken")
	t:expect(tostring(err)):contains("UNKNOWN")
end)

prova.test("requests are HTTPS unless scheme = http is passed", { covers = C .. "scheme" }, function(t)
	local m, host = registry(t)
	local ok = pcall(oci.manifest, host .. "/acme/app:v1", { timeout = "5s" })
	t:expect(ok, "HTTPS to a plain-HTTP registry"):is_false()
	t:expect(manifest_asks(m) == 0 or m:received()[1].matched ~= true, "no HTTP request answered"):is_true()
	ok = pcall(oci.manifest, host .. "/acme/app:v1", { scheme = "ftp" })
	t:expect(ok, "an unknown scheme"):is_false()
	t:expect(oci.manifest(host .. "/acme/app:v1", { scheme = "http" }).status):equals("published")
end)

prova.test("wait_for asks until published, and raises at once on anything else", { covers = C .. "wait-for" }, function(t)
	local m, host, state = registry(t)
	local got = oci.wait_for(host .. "/acme/app:later", { timeout = "10s", every = "100ms", scheme = "http" })
	t:expect(got.digest):equals(DIGEST)
	t:expect(state.asks.later, "asks before it turned up"):gte(3)

	local started = os.time()
	local ok, err = pcall(oci.wait_for, host .. "/acme/app:broken", { timeout = "20s", every = "100ms", scheme = "http" })
	t:expect(ok):is_false()
	t:expect(tostring(err)):contains("500")
	t:expect(os.time() - started, "seconds before raising"):lte(3)
	t:expect(state.asks.broken, "asks of a broken tag"):lte(2)

	ok, err = pcall(oci.wait_for, host .. "/acme/app:never", { timeout = "1s", every = "200ms", scheme = "http", message = "never came" })
	t:expect(ok):is_false()
	t:expect(tostring(err)):contains("never came")
end)

prova.test("published is a remind condition: false while missing, the digest once out", { covers = C .. "remind" }, function(t)
	local _, host = registry(t)
	local waiting = oci.published(host .. "/acme/app:never", { scheme = "http" })
	t:expect(waiting()):is_false()
	local out = oci.published(host .. "/acme/app:v1", { scheme = "http" })()
	t:expect(type(out)):equals("string")
	t:expect(out):contains(DIGEST)
	t:expect(out):contains("acme/app:v1")
end)
