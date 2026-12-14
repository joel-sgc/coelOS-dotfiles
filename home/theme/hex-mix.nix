# A pure hex-color interpolator (`mix a b t` -> hex, t=0 is a, t=1 is b),
# used to derive a theme's login/lock-screen backdrop tint from its
# `primary` slot without hand-tuning three more hex literals per palette
# file. Plain `builtins` only, no `lib` -- home/theme/default.nix (this
# file's only caller, via pal-qml.nix) is imported bare with zero arguments
# all over the tree (modules/boot-splash.nix, modules/greeter.nix, every
# home/*.nix consumer), so adding a `{ lib }:` requirement here would mean
# threading `lib` through every one of those call sites for one small
# feature.
let
  hexVal = {
    "0" = 0;
    "1" = 1;
    "2" = 2;
    "3" = 3;
    "4" = 4;
    "5" = 5;
    "6" = 6;
    "7" = 7;
    "8" = 8;
    "9" = 9;
    a = 10;
    b = 11;
    c = 12;
    d = 13;
    e = 14;
    f = 15;
    A = 10;
    B = 11;
    C = 12;
    D = 13;
    E = 14;
    F = 15;
  };
  hexDigits = "0123456789abcdef";
  digit = n: builtins.substring n 1 hexDigits;
  toHex2 = n: digit (n / 16) + digit (n - (n / 16) * 16);
  strip = s: if builtins.substring 0 1 s == "#" then builtins.substring 1 6 s else s;
  byte = hex: i:
    let s = builtins.substring i 2 hex;
    in hexVal.${builtins.substring 0 1 s} * 16 + hexVal.${builtins.substring 1 1 s};
  clamp = n: if n < 0 then 0 else if n > 255 then 255 else n;
in
{
  mix =
    a: b: t:
    let
      ca = strip a;
      cb = strip b;
      blend = i:
        let
          va = byte ca i;
          vb = byte cb i;
        in
        toHex2 (clamp (builtins.floor (va + (vb - va) * t + 0.5)));
    in
    "#" + blend 0 + blend 2 + blend 4;
}
