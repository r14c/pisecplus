{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
}:

let
  version = "0.10.2";
  hash = "sha256-YtZGWv4N6Qs/1WSfeRvZGD6Eq33JrimC1QRjGhkKBcI=";
in

buildNpmPackage {
  pname = "mcp-server-memory";
  inherit version;

  src = fetchFromGitHub {
    owner = "r14c";
    repo = "mcp-server-memory-sqlite";
    tag = "v${version}";
    inherit hash;
  };

  npmDepsHash = "sha256-cV1On76Ng4oOrdUphDcSgdb9V3211QQQy4NfOKHf9es=";

  meta = {
    description = "MCP server for enabling memory through a SQLite-backed knowledge graph";
    homepage = "https://github.com/r14c/mcp-server-memory-sqlite";
    license = lib.licenses.apple-psl20;
    mainProgram = "mcp-server-memory";
    platforms = lib.platforms.all;
  };
}
