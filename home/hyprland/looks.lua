-- Theme-dependent values only (home/theme/default.nix's active palette).
-- Split out of hyprland.lua on purpose: a theme switch (coel-theme-switch,
-- home/theme-cache.nix) only ever replaces this one small file, never the
-- real hyprland.lua -- confirmed live, replacing the whole ~600-line file
-- caused a brief "config not found" blip (something, most likely
-- Hyprland's own file-watcher, noticed the delete-then-recreate and tried
-- to reload in between). hyprland.lua never changes across a theme
-- switch, so nothing should ever need to touch it for one.
return {
  blue = "@blue@",
  yellow = "@yellow@",
  overlay1 = "@overlay1@",
  base = "@base@",
  surface2 = "@surface2@",
}
