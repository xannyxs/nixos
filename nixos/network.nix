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

      # checkReversePath = false;
      # libvirt VMs (virbr0) may only use the host's DHCP and DNS (dnsmasq),
      # not every service running on it.
      interfaces.virbr0 = {
        allowedUDPPorts = [
          53
          67
        ];
        allowedTCPPorts = [ 53 ];
      };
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
    # Don't answer mDNS on every network; don't advertise this laptop.
    openFirewall = false;
    settings.publish."disable-publishing" = true;
  };
}
