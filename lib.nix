{ lib }:

let
  # Recursively strip nulls so option defaults don't leak into JSON.
  # Preserves empty lists/attrsets the user explicitly set.
  removeNull =
    x:
    if builtins.isAttrs x then
      lib.filterAttrs (_: v: v != null) (lib.mapAttrs (_: v: removeNull v) x)
    else if builtins.isList x then
      map removeNull x
    else
      x;
in
{
  inherit removeNull;
}
