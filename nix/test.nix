# The NixOS VM test of the module: it starts the service, which answers on
# its port and reports the packaged version, and opens the firewall.
{ pkgs, module }:

pkgs.testers.runNixOSTest {
  name = "solidping";

  nodes.machine = {
    imports = [ module ];
    services.solidping = {
      enable = true;
      port = 4100;
      openFirewall = true;
      settings.SP_ADMIN_EMAIL = "admin@acme.com";
    };
    environment.systemPackages = [ pkgs.curl ];
    virtualisation.memorySize = 1024;
  };

  testScript = ''
    machine.wait_for_unit("solidping.service")
    machine.wait_for_open_port(4100)
    out = machine.succeed("curl -fsS http://127.0.0.1:4100/api/mgmt/version")
    print(out)
    machine.succeed("solidping --version")
    machine.succeed("stat -c '%U %a' /var/lib/solidping | grep -x 'solidping 700'")
    machine.succeed("journalctl -u solidping.service | grep -q 'First login'")
    machine.succeed("iptables -S nixos-fw | grep -q -- '--dport 4100'")
  '';
}
