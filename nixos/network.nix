# Wifi, DNS, tailscale, firewall and printing.
{ ... }:

{
  networking = {
    nftables.enable = true;

    networkmanager = {
      enable = true;
      dns = "systemd-resolved";
      wifi.macAddress = "random";
    };

    firewall = {
      enable = true;
      allowPing = false;
      allowedUDPPorts = [
        9998
      ];
      allowedTCPPorts = [
        5500
        9998
      ];

      # checkReversePath = false;
      trustedInterfaces = [ "virbr0" ];
      # trustedInterfaces = [ config.services.tailscale.interfaceName ];
      # allowedUDPPorts = [ config.services.tailscale.port ];
    };
  };

  services.resolved.enable = true;

  systemd.network.wait-online.enable = false;
  boot.initrd.systemd.network.wait-online.enable = false;

  # ── Tailscale ───────────────────────────────────────────────
  services.tailscale.enable = true;
  systemd.services.tailscaled.serviceConfig.Environment = [
    "TS_DEBUG_FIREWALL_MODE=nftables"
  ];

  # ── Printing ────────────────────────────────────────────────
  services.printing.enable = true;
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
  };
}
