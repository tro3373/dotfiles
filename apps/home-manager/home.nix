{ pkgs, ... }:
{
  home.stateVersion = "24.11";
  programs.home-manager.enable = true;

  # single-user official installer does not enable flakes by default; enable declaratively.
  nix.package = pkgs.nix;
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  home.packages = [
    # Add CLIs here, e.g. pkgs.ripgrep pkgs.fd pkgs.jq
    pkgs.go_1_27
    pkgs.nodejs_latest
    pkgs.deno
    pkgs.uv
    pkgs.bun
    pkgs.nix-direnv
    (pkgs.google-cloud-sdk.withExtraComponents [
      pkgs.google-cloud-sdk.components.gke-gcloud-auth-plugin
    ])
  ];

  programs.mise.enable = true;
}
