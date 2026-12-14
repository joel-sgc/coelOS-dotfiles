{ theme }:

# home/fastfetch.nix's translation: the two accent groups (hardware/
# software sections) don't match any single onedark slot by design (see
# onedark.nix's own header comment on this file's divergent values) --
# picked onto the nearest semantic tones so a palette swap still reaches it.
{
  software = theme.teal;
  hardware = theme.mauve;
}
