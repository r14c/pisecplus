# Minimal consumer example: enable the sandboxed playwright MCP server.
#
# The implementation (jail package, programs.mcp entry, shared artifact dir,
# pi-sandbox read grant) is shipped as programs.pi.services.playwright in
# modules/services-playwright.nix. Importing this module is the same as setting
# that option, and shows the shape of a consumer's settings module.
{ ... }:

{
  programs.pi.services.playwright.enable = true;
}
