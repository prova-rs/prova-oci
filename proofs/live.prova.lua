-- Self-test for prova-oci, live tier: public images on GHCR and Docker Hub, asked anonymously. Needs
-- the network. HEAD requests don't count against Docker Hub's anonymous pull limit.
-- docs/design/contract.md, "What is proven where".

local oci = require("oci")
local C = "docs/design/contract.md#"

-- Stable, public, and pinned to a release tag that won't be rebuilt.
local GHCR = "ghcr.io/oras-project/oras:v1.2.0"
local HUB = "alpine:3.20"

prova.test("public images on GHCR and Docker Hub are found through each registry's own challenge", {
	requires = { "network" }, timeout = "120s", covers = C .. "live-registries",
}, function(t)
	for _, ref in ipairs({ GHCR, HUB }) do
		local got = oci.manifest(ref)
		t:expect(got.status, ref):equals("published")
		t:expect(got.digest, ref):matches("^sha256:%x+$")
		t:expect(#got.digest, ref):equals(71)
		t:expect(got.media_type, ref):matches("^application/vnd%.")
	end
end)

prova.test("a tag that was never pushed is missing on a public registry", {
	requires = { "network" }, timeout = "120s", covers = C .. "live-registries",
}, function(t)
	t:expect(oci.manifest("ghcr.io/oras-project/oras:prova-oci-never-pushed").status):equals("missing")
end)

-- alpine 3.20's linux/amd64 image manifest, pinned by digest: a single platform, read from its config.
local ALPINE_AMD64 = "alpine@sha256:c64c687cbea9300178b30c95835354e34c4e4febc4badfe27102879de0483b5e"

prova.test("public multi-platform images list amd64 and arm64, with attestations kept apart", {
	requires = { "network" }, timeout = "120s", covers = C .. "live-platforms",
}, function(t)
	for _, ref in ipairs({ GHCR, HUB }) do
		local m = oci.manifest(ref, { platforms = true })
		local seen = {}
		for _, p in ipairs(m.platforms) do
			seen[p.os .. "/" .. p.architecture] = true
			t:expect(p.os, ref .. " lists no attestation as a platform"):never():equals("unknown")
		end
		t:expect(seen["linux/amd64"], ref .. " linux/amd64"):is_true()
		t:expect(seen["linux/arm64"], ref .. " linux/arm64"):is_true()
		t:expect(#m.attestations, ref .. " attestations"):gte(1)
		t:expect(oci.manifest(ref, { platform = "linux/arm64" }).platform_digest, ref):matches("^sha256:%x+$")
	end
	t:expect(oci.manifest(HUB, { platform = "linux/mips64le" }).status, "a platform alpine doesn't build"):equals("missing")
end)

prova.test("a single-platform manifest pinned by digest yields one platform from its config", {
	requires = { "network" }, timeout = "120s", covers = C .. "live-platforms",
}, function(t)
	local m = oci.manifest(ALPINE_AMD64, { platforms = true })
	t:expect(#m.platforms):equals(1)
	t:expect(m.platforms[1].os):equals("linux")
	t:expect(m.platforms[1].architecture):equals("amd64")
end)
