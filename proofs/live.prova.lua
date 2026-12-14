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
