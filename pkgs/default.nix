# Custom packages
# Build them using 'nix build .H<pkg_name>
pkgs: let
  vim-custom = pkgs.callPackage ./vim {};
in {
  # Editor
  inherit vim-custom;

  # Typst pages with links into code
  reading = pkgs.callPackage ./reading {inherit vim-custom;};

  # Development utilities
  cargo-errors = pkgs.callPackage ./cargo-errors {};
  clippy-issues = pkgs.callPackage ./clippy-issues {};
}
