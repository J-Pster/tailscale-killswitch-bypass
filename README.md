# tailscale-killswitch-bypass

Run [Tailscale](https://tailscale.com) on Linux next to a VPN whose **kill switch is on**, without turning the kill switch off.

It was written for the Proton VPN Linux app. It should also work with other WireGuard-style VPNs that route traffic through their own policy-routing table, but those are untested.

## The problem

With Proton VPN connected and its kill switch on, Tailscale breaks:

- `sudo tailscale up` hangs and never prints a login URL.
- `tailscale status` shows this machine as `offline`, or just `Logged out.`
- The `tailscaled` log shows `doLogin` never finishing and uploads failing with `context deadline exceeded`.

The rest of the internet works fine, and so does Tailscale once the VPN is disconnected.

## Why it happens

Three things combine:

1. **Tailscale marks its own packets** with fwmark `0x80000`, so they don't loop back into the Tailscale interface. Its ip rule at priority `5210` sends marked packets to the `main` routing table.
2. **The kill switch blackholes `main`.** Proton adds a dummy interface (`pvpnksintrf0`) with a low-metric default route in `main`. Anything that uses `main`'s default route is dropped.
3. **Normal traffic never looks at `main`'s default.** It reaches the VPN through a separate rule (`not fwmark X lookup <table>`, priority ~30869) pointing at a table whose only route is `default dev proton0`.

So every app reaches the internet through the tunnel, except `tailscaled`. Its marked packets hit rule 5210 first, use `main`, and fall into the kill switch.

```
$ ip rule
0:      from all lookup local
5210:   from all fwmark 0x80000/0xff0000 lookup main      <- Tailscale's own traffic
5230:   from all fwmark 0x80000/0xff0000 lookup default
5250:   from all fwmark 0x80000/0xff0000 unreachable
5270:   from all lookup 52                                <- traffic to other tailnet devices
30868:  from all lookup main suppress_prefixlength 0
30869:  not from all fwmark 0xea13b2c lookup 245447468    <- Proton: everything else -> proton0
32766:  from all lookup main

$ ip route
default via 100.85.0.1 dev pvpnksintrf0 proto static metric 98   <- kill switch blackhole
default via 192.168.1.1 dev wlan0     proto dhcp metric 600
```

## The fix

While the VPN is up, add two rules just before Tailscale's:

```
5200:  from all fwmark 0x80000/0xff0000 lookup main suppress_prefixlength 0
5201:  from all fwmark 0x80000/0xff0000 lookup <VPN table>
```

- **5200** keeps specific routes from `main`, such as your LAN and the VPN server's endpoint, but ignores default routes. Direct connections to devices on your LAN keep working.
- **5201** sends everything else from `tailscaled` into the VPN tunnel.

Tailscale's traffic now goes **through** the VPN, and the kill switch is never touched. If the tunnel drops, the VPN's table empties, the rules are removed, and Tailscale's traffic is blocked like everything else.

The VPN table id can change between connections, and the rules must disappear when the VPN is off. So a small service checks every 3 seconds and keeps the rules in sync, for IPv4 and IPv6.

## Install

Requirements: Linux with systemd, `iproute2`, and Tailscale installed.

```bash
git clone https://github.com/J-Pster/tailscale-killswitch-bypass.git
cd tailscale-killswitch-bypass
./install.sh
```

`install.sh` asks for your sudo password and:

- copies the script to `/usr/local/sbin/tailscale-killswitch-bypass`
- installs and starts `tailscale-killswitch-bypass.service`
- creates `/etc/default/tailscale-killswitch-bypass` with commented settings, if missing

Then connect your VPN and log in to Tailscale as usual:

```bash
sudo tailscale up
```

## Check that it works

With the VPN connected:

```bash
tailscale-killswitch-bypass status
```

```
IPv4: VPN table: 245447468
  5200:  from all fwmark 0x80000/0xff0000 lookup main suppress_prefixlength 0
  5201:  from all fwmark 0x80000/0xff0000 lookup 245447468
IPv6: VPN table: 245447468
  ...
```

Then:

```bash
tailscale status                   # this machine should not say "offline"
tailscale ping <another-device>    # should get a pong
curl https://ipinfo.io/org         # should still show your VPN provider
```

Logs:

```bash
journalctl -t tailscale-killswitch-bypass
```

## Settings

Edit `/etc/default/tailscale-killswitch-bypass`, then `sudo systemctl restart tailscale-killswitch-bypass`.

| Variable | Default | What it does |
|---|---|---|
| `TSKB_VPN_IFACE` | `^(proton\|wg\|nordlynx\|mullvad\|pvpn-\|tun)` | Regex for the VPN interface. A routing table whose default route uses a matching interface is treated as the VPN table. |
| `TSKB_TABLE` | (detect) | Force a table id instead of detecting it. |
| `TSKB_INTERVAL` | `3` | Seconds between checks. |
| `TSKB_PRIO_LOCAL` | `5200` | Priority of the LAN rule. Must be below 5210. |
| `TSKB_PRIO_VPN` | `5201` | Priority of the VPN rule. Must be below 5210. |

If `status` says `VPN table: not found` while your VPN is connected, run `ip rule` and `ip route show table <id>` for each numeric table. Find the one whose default route goes through your VPN interface, then set `TSKB_VPN_IFACE` or `TSKB_TABLE`.

## Commands

```
tailscale-killswitch-bypass          run as a daemon (used by the service)
tailscale-killswitch-bypass status   show the detected VPN table and current rules
tailscale-killswitch-bypass once     apply the rules once and exit (root)
tailscale-killswitch-bypass clean    remove the rules and exit (root)
```

## Uninstall

```bash
./uninstall.sh
```

This stops the service, removes the rules and deletes the installed files. The settings file in `/etc/default` is kept.

## Trade-offs and limits

- **Everything Tailscale sends goes through the VPN**, including connections to peers outside your LAN. NAT traversal through a VPN fails more often, so some peers may connect through a Tailscale DERP relay instead of directly, which is slower. Peers on the same LAN still connect directly, thanks to rule 5200.
- **Only VPNs that use a separate policy-routing table** are covered: Proton VPN's app, `wg-quick`, and probably Mullvad and NordVPN's NordLynx. VPNs that put their routes straight into `main`, such as many OpenVPN setups, are a different situation, and this tool will find no table for them.
- **Exit nodes and subnet routers** advertised from this machine are not handled.
- **Tested on:** Ubuntu 24.04, Tailscale 1.106, Proton VPN GTK app 4.20, with the standard kill switch. Reports for other VPNs and distros are welcome.

## Related

- [bondocodo/tailscale-over-vpn](https://github.com/bondocodo/tailscale-over-vpn) takes a different approach: it routes `100.64.0.0/10` to Tailscale's table at high priority and keeps an iptables accept rule for `tailscale0`.

## License

MIT
