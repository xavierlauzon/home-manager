{
  lib,
  buildNpmPackage,
  fetchzip,
  nodejs_22,
}:
# Official Mantine documentation MCP server (@mantine/mcp-server).
# Exposes search_docs / get_item_doc / get_item_props / list_items / get_api
# over stdio; fetches the docs index from https://mantine.dev/mcp at runtime.
# Tarball ships prebuilt bin/cjs/esm, so no build phase needed.
buildNpmPackage rec {
  pname = "mantine-mcp";
  version = "9.9.1";

  src = fetchzip {
    url = "https://registry.npmjs.org/@mantine/mcp-server/-/mcp-server-${version}.tgz";
    hash = "sha256-QaWMAzKgCknjRNFuFABdhC+xQyUXKz8Wj6Fih5YWgOQ=";
  };

  nativeBuildInputs = [nodejs_22];

  # npm tarball ships no package-lock.json; use the generated lockfile pinned
  # to the same version.
  postPatch = ''
    cp ${./package-lock.json} ./package-lock.json
  '';

  dontNpmBuild = true;
  npmDepsHash = "sha256-2nwY/e56U8TKc1/wR167nA309QS/4V+AB2RQYw3StOQ=";

  # Scoped npm bin lands at bin/@mantine/mcp-server; expose it as bin/mcp-server.
  postInstall = ''
    ln -s @mantine/mcp-server $out/bin/mcp-server
  '';

  meta = with lib; {
    description = "Official MCP server for Mantine documentation (components, hooks, props, API)";
    homepage = "https://mantine.dev/guides/llms";
    license = licenses.mit;
    maintainers = with maintainers; [];
    mainProgram = "mcp-server";
  };
}
