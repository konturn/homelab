# Network Architecture

This document describes the homelab network topology, VLAN structure, and traffic routing.

## Network Diagram

```
                                    ┌─────────────────────┐
                                    │      INTERNET       │
                                    └──────────┬──────────┘
                                               │
                        ┌──────────────────────┼──────────────────────┐
                        │                      │                      │
                        ▼                      ▼                      ▼
              ┌─────────────────┐    ┌─────────────────┐    ┌─────────────────┐
              │   WAN (DHCP)    │    │   Mullvad VPN   │    │   Tailscale     │
              │ enx6c1ff76b2ec9 │    │ us-chi-wg-201   │    │   tailscale0    │
              └────────┬────────┘    └────────┬────────┘    └────────┬────────┘
                       │                      │                      │
                       └──────────────────────┼──────────────────────┘
                                              │
                                    ┌─────────▼─────────┐
                                    │   ROUTER HOST     │
                                    │ router.lab.nkontur│
                                    │                   │
                                    │   bond0 (LACP)    │
                                    │ enp4s0f0+enp4s0f1 │
                                    └─────────┬─────────┘
                                              │
           ┌──────────────────────────────────┼──────────────────────────────────┐
           │                                  │                                  │
     ┌─────┴─────┐  ┌─────┴─────┐  ┌─────┴─────┐  ┌─────┴─────┐  ┌─────┴─────┐  ┌─────┴─────┐
     │  VLAN 2   │  │  VLAN 3   │  │  VLAN 4   │  │  VLAN 5   │  │  VLAN 6   │  │  VLAN 7   │
     │ External  │  │ Internal  │  │   Mgmt    │  │   Guest   │  │    IoT    │  │ Reserved  │
     │10.2.0.0/16│  │10.3.0.0/16│  │10.4.0.0/16│  │10.5.0.0/16│  │10.6.0.0/16│  │10.7.0.0/16│
     └───────────┘  └───────────┘  └───────────┘  └───────────┘  └───────────┘  └───────────┘
```

## VLAN Breakdown

All VLANs use macvlan Docker networks, allowing containers to have their own IP addresses on the physical network.

### VLAN 2 — External (10.2.0.0/16)

**Purpose:** Internet-facing services accessible from outside the network.

| IP Range | Purpose |
|----------|---------|
| 10.2.0.1 | Gateway (bond0.2) |
| 10.2.0.0/18 | Docker container pool |
| 10.2.32.1 | nginx (reverse proxy) |

**Services:**
- **nginx** (10.2.32.1) — Main reverse proxy for all external traffic
- **Plex** — Media streaming (also on internal for LAN access)
- **Nextcloud** — File sync and sharing
- **Bitwarden** (Vaultwarden) — Password manager (LAN + tailnet only)
- **Audioserve** — Audiobook streaming (LAN + tailnet only)
- **Blog** — static files served by nginx (WordPress retired, see docker/wordpress/README.md)
- **Ombi** — Media request management (public: friends use it without Tailscale)

**Egress:** Direct to WAN (not through Mullvad VPN).

---

### VLAN 3 — Internal (10.3.0.0/16)

**Purpose:** Lab services not exposed to the internet.

| IP Range | Purpose |
|----------|---------|
| 10.3.0.1 | Gateway (bond0.3) |
| 10.3.0.0/18 | Docker container pool |
| 10.3.32.1 | lab_nginx (internal reverse proxy) |
| 10.3.32.2 | PiHole (DNS ad-blocking) |
| 10.3.32.3 | Deluge (torrent client) |
| 10.3.32.13 | Home Assistant (`homeassistant_ip`, interface `int0`) |
| 10.3.32.14 | petlibro-camera RTSP for Frigate (`petlibro_camera_ip`, docs/petlibro-camera.md) |
| 10.3.64.0 - 10.3.127.255 | DHCP range |

**Services:**
- **lab_nginx** (10.3.32.1) — Internal reverse proxy
- **PiHole** (10.3.32.2) — DNS server with ad-blocking
- **Deluge** (10.3.32.3) — Torrent client (egresses via Mullvad)
- **GitLab** — Source control and CI/CD
- **OpenClaw gateway** (moltbot) — AI assistant
- **Radarr/Sonarr/Prowlarr** — Media automation
- **InfluxDB/Grafana** — Metrics and dashboards
- **Paperless-ngx** — Document management
- **Home Assistant** (multi-homed, also on IoT + External)

**Egress:** Routes through Mullvad VPN (marked traffic → route table 252).
Exceptions via WAN: excel-vm (all traffic), and Home Assistant to the
connected-vehicle service hosts in `networking/iptables/wan-bypass-ha.hosts`,
which reject VPN egress (ipset `wan_bypass_ha`, docs/FIREWALL.md "WAN bypass
for Home Assistant"). HA's other traffic stays on Mullvad.

---

### VLAN 4 — Management (10.4.0.0/16)

**Purpose:** Infrastructure management, switches, IPMI, Wi-Fi.

| IP Range | Purpose |
|----------|---------|
| 10.4.0.1 | Gateway (bond0.4) / DHCP server |
| 10.4.0.0/18 | Docker container pool |
| 10.4.64.0 - 10.4.127.255 | DHCP range |
| 10.4.128.x | Static device reservations |

**Devices:**
- **Movie Switch** (10.4.128.3) — Managed switch
- **Office Switch** (10.4.128.4) — Managed switch
- **IPMI** (10.4.128.7) — Server management interface
- **UPS** (10.4.128.8) — Network-connected UPS
- **Wi-Fi controller** (10.4.128.10, `iap.lab.nkontur.com`) — Aruba Instant virtual controller address, served by whichever AP is the conductor
- **movie-ap / office-ap** (10.4.128.11 / .12) — Aruba AP-515s (DHCP reservations)
- **Access Points** (10.4.128.21-23) — WiFi APs

**Access:** Full routing privileges, can reach all other VLANs.

---

### VLAN 5 — Guest (10.5.0.0/16)

**Purpose:** Guest WiFi network with limited access.

| IP Range | Purpose |
|----------|---------|
| 10.5.0.1 | Gateway (bond0.5) |
| 10.5.64.0 - 10.5.127.255 | DHCP range |

**Access:** Internet only; isolated from the other VLANs (no hairpin to nginx).

---

### VLAN 6 — IoT (10.6.0.0/16)

**Purpose:** IoT devices, home automation, multiroom audio.

| IP Range | Purpose |
|----------|---------|
| 10.6.0.1 | Gateway (bond0.6) |
| 10.6.0.0/18 | Docker container pool |
| 10.6.32.x | Container static IPs |
| 10.6.64.0 - 10.6.127.255 | DHCP range |
| 10.6.128.x | Static device reservations |

**Container Services:**
| IP | Service |
|----|---------|
| 10.6.32.2 | Snapserver (multiroom audio server) |
| 10.6.32.3 | Mosquitto (MQTT broker) |
| 10.6.32.5 | iot_nginx (IoT reverse proxy) |
| 10.6.32.6 | Ambient Weather bridge |
| 10.6.32.7 | Mopidy (music player) |
| 10.6.32.24 - 10.6.32.31 | AirPlay receivers, one per audio zone (`airplay_*`, docs/AUDIO.md) |
| 10.6.32.9 | petlibro-camera, LAN access to the feeder camera (`petlibro_camera_iot_ip`) |
| 10.6.32.10 | iot-dns, the IoT devices' resolver (`iot_dns_ip`, [IoT resolver](#iot-resolver)) |
| 10.6.32.11 | lr4-broker, the Litter-Robots' MQTT broker (`lr4_broker_address`, docs/litter-robot.md) |

**Physical Devices:**
| IP | Device |
|----|--------|
| 10.6.128.3 | Denon receiver |
| 10.6.128.4 | Projector |
| 10.6.128.5 | Shield TV |
| 10.6.128.6 | Z-Wave satellite (Raspberry Pi) |
| 10.6.128.9 | Doorbell camera |
| 10.6.128.11 | Satellite-2 (Raspberry Pi, document scanner) |
| 10.6.128.14 | Back camera |
| 10.6.128.15 | Bedroom air quality sensor |
| 10.6.128.16 | Weather station |
| 10.6.128.18 | Robot vacuum |
| 10.6.128.19 | Apple TV |
| 10.6.128.20 | Zigbee radio |
| 10.6.128.21 | Frame TV (Samsung, Wi-Fi) |
| 10.6.128.22, .23 | Thermador hood, range |
| 10.6.128.24 | Brother printer |
| 10.6.128.25 | NETGEAR GS308EP PoE switch (management address; moving it to VLAN 4 is a rack-day job) |
| 10.6.128.26 | Miele dishwasher |
| 10.6.128.27, .28 | Litter-Robot 4 (two); local MQTT target is lr4-broker (docs/litter-robot.md) |
| 10.6.128.29 | PETLIBRO feeder |

**Egress:** Routes through Mullvad VPN (marked traffic). Devices in the
`iot_no_wan` ipset have no internet at all (docs/FIREWALL.md).

**DNS:** IoT devices resolve through iot-dns only ([IoT resolver](#iot-resolver)).

---

### VLAN 7 — Reserved (10.7.0.0/16)

**Purpose:** Reserved for future use.

| IP Range | Purpose |
|----------|---------|
| 10.7.0.1 | Gateway (bond0.7) |
| 10.7.64.0 - 10.7.127.255 | DHCP range |

**Egress:** Routes through Mullvad VPN (marked traffic).

---

## Service-to-Network Mapping

### Multi-homed Containers

Some containers need access to multiple networks:

| Container | Networks | Reason |
|-----------|----------|--------|
| homeassistant | internal, iot, external | Controls IoT devices, exposes UI externally, uses internal DNS |
| plex | external, internal | External streaming + local media access |
| ombi | external, internal | External requests + internal API calls |

### Network Isolation by Service Type

```
┌─────────────────────────────────────────────────────────────────────────┐
│                           EXTERNAL (VLAN 2)                              │
│  nginx ─── nextcloud ─── bitwarden ─── plex ─── audioserve             │
└────────────────────────────────────┬────────────────────────────────────┘
                                     │ (homeassistant, plex, ombi)
┌────────────────────────────────────┴────────────────────────────────────┐
│                           INTERNAL (VLAN 3)                              │
│  gitlab ─── openclaw ─── radarr ─── sonarr ─── pihole ─── grafana       │
│  deluge ─── influxdb ─── paperless ─── prowlarr ─── lab_nginx           │
└────────────────────────────────────┬────────────────────────────────────┘
                                     │ (homeassistant)
┌────────────────────────────────────┴────────────────────────────────────┐
│                              IoT (VLAN 6)                                │
│  snapserver ─── mosquitto ─── zigbee2mqtt ─── mopidy ─── amcrest2mqtt   │
│  snapclient_* ─── ambientweather ─── iot_nginx                          │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Traffic Flow

### External Request → Service

```
Internet
    │
    ▼ (port 443, 32400)
┌──────────────────┐
│   WAN Interface  │ ─── DNAT ───┐
│ enx6c1ff76b2ec9  │             │
└──────────────────┘             │
                                 ▼
                    ┌─────────────────────┐
                    │   nginx (10.2.32.1) │
                    │   Reverse Proxy     │
                    └──────────┬──────────┘
                               │
              ┌────────────────┼────────────────┐
              ▼                ▼                ▼
        ┌──────────┐    ┌──────────┐    ┌──────────┐
        │ Nextcloud│    │   Plex   │    │Bitwarden │
        └──────────┘    └──────────┘    └──────────┘
```

**Port Forwarding Rules (iptables PREROUTING):**
- Port 443 → nginx (10.2.32.1):443
- Port 32400 → nginx (10.2.32.1):32400 (Plex direct)

Behind 443, Vaultwarden, Audioserve and Home Assistant answer only LAN and
tailnet sources (see "Services restricted to LAN + tailnet" below).

### Internal Service → Internet (via Mullvad)

```
┌─────────────────────────────────────────────────────────────┐
│                    INTERNAL/IoT Container                    │
│                    (e.g., Deluge on VLAN 3)                  │
└──────────────────────────┬──────────────────────────────────┘
                           │
                           ▼ (destination not 10.0.0.0/8)
                    ┌──────────────┐
                    │ iptables     │
                    │ mangle       │ ─── MARK 0x1
                    │ PREROUTING   │
                    └──────┬───────┘
                           │
                           ▼ (policy routing: mark 0x1 → table 252)
                    ┌──────────────────┐
                    │ Route Table 252  │
                    │ (mullvad)        │
                    └────────┬─────────┘
                             │
                             ▼
                    ┌────────────────────┐
                    │ Mullvad WireGuard  │
                    │  us-chi-wg-201     │ ─── MASQUERADE ───► Internet
                    └────────────────────┘
```

**Traffic Marking (mangle table):**
- Traffic from VLAN 3 (internal) destined outside 10.0.0.0/8 → marked
- Traffic from VLAN 6 (iot) destined outside 10.0.0.0/8 → marked
- Traffic from VLAN 7 destined outside 10.0.0.0/8 → marked
- Except traffic to the router's own addresses (`-m addrtype --dst-type LOCAL -j RETURN`, first rule): the WAN address is hairpin-DNATed to nginx and must not go into the tunnel

**Kill Switch:**
Route table 252 has a `prohibit` route as fallback — if Mullvad is down, traffic is blocked rather than leaking to WAN.
In addition, the FORWARD chain REJECTs any fwmark 0x1 packet whose output interface is the WAN.

### LAN Device → External Service (Hairpin NAT)

When LAN clients on VLAN 3, 4 or 6 access external services via public DNS:

```
┌────────────────────┐
│   LAN client       │
│ (10.3/10.4/10.6)   │
└─────────┬──────────┘
          │ (destination: public IP)
          ▼
   ┌──────────────────┐
   │ ipset: wan_ip    │ ─── matches public WAN IP
   └────────┬─────────┘
            │
            ▼ DNAT to nginx (10.2.32.1)
   ┌────────────────────────────────────┐
   │         nginx (10.2.32.1)          │
   └────────────────────────────────────┘
            │
            ▼ no SNAT: nginx sees the real 10.x source
   ┌────────────────────────────────────┐
   │ Reply is routed back via the router│
   └────────────────────────────────────┘
```

VLAN 3/6 traffic is marked for Mullvad in mangle PREROUTING, which runs before
the DNAT. Packets addressed to one of the router's own addresses (`addrtype
LOCAL`, which includes the WAN address) skip the mark, so hairpinned VLAN 3/6
flows are routed to nginx by the main table instead of into the tunnel.
Internet-bound traffic is still marked. FORWARD then accepts them only as
DNATed flows (`--ctstate DNAT`) to nginx on 443 and 32400, the ports the WAN
exposes; direct connections from VLAN 3/6 to the nginx address stay blocked. Clients using Pi-hole do not hairpin at
all, because Pi-hole answers `*.nkontur.com` with the nginx address.

---

## Remote Access

Remote access is via Tailscale (`tailscale0`, subnet router for 10.2/10.3/10.4/10.6).
The former WireGuard tunnels `wg0`/`wg1` and the `wg-mullvad` failover interface have been removed.

### Tailscale on the router

Managed by the `configure-tailscale` role (`ansible/roles/configure-tailscale/`):

- **Package:** `tailscale` from the official apt repository (`pkgs.tailscale.com`,
  signed-by keyring), pinned in `/etc/apt/preferences.d/tailscale`. Set
  `tailscale_version` to hold an exact version; otherwise the installed one is kept.
- **Service:** `tailscaled` enabled and running, UDP 41641 (`/etc/default/tailscaled`).
- **Node prefs**, enforced with `tailscale set` (never re-authenticates):
  `--advertise-routes=10.2.0.0/16,10.3.0.0/16,10.4.0.0/16,10.6.0.0/16`,
  `--accept-dns=false` (the router keeps its own resolvers),
  `--accept-routes=false` (tailnet routes would land in table 52, see below).
- **Login:** if the node is logged out, the role logs in with the auth key from Vault
  (`homelab/infrastructure/tailscale`, field `auth_key`, optional). Without a working
  key it starts an interactive login and writes the login URL to
  `/root/tailscale-login-url.txt` (mode 0600, never logged); the file is removed once
  the node is running. To finish non-interactively instead, store a pre-authorized,
  single-use key and redeploy:
  `vault kv patch -mount=homelab infrastructure/tailscale auth_key=-` (key on stdin).
- **Key expiry:** disable key expiry for the router in the admin console; when its node
  key expires the router drops off the tailnet until it is logged in again.

### Coexistence with Mullvad policy routing

| Traffic | Path |
|---------|------|
| tailscaled control, DERP, WireGuard UDP | Router-originated and fwmark `0x80000`; rule 5210 sends it to `main`, i.e. the WAN. The Mullvad rule matches only fwmark `0x1`, which is set in mangle PREROUTING for VLAN 3/6/7 *ingress*, never on router OUTPUT, so the kill switch does not apply. |
| Tailnet client → LAN (subnet route) | Arrives on `tailscale0`, forwarded to the VLAN, masqueraded to the router's VLAN address (`ts-postrouting`). LAN services see a 10.x source. |
| VLAN 3/6/7 → tailnet peer (100.64.0.0/10) | Marked `0x1`, but rule 5270 (table 52, Tailscale) is consulted before rule 30000 (Mullvad), so it goes out `tailscale0`. |

Rule 5270 is why the router must not accept tailnet routes: an advertised `0.0.0.0/0`
or `10.0.0.0/8` would land in table 52 and win over both the Mullvad table and `main`.

Verify after changes:

```bash
ip rule                                    # 5210-5270 Tailscale, 30000 Mullvad
ip route get "$(getent ahostsv4 controlplane.tailscale.com | awk 'NR==1{print $1}')" mark 0x80000   # dev = WAN
tailscale netcheck                         # UDP: true
tailscale debug prefs | jq '{RouteAll, CorpDNS, AdvertiseRoutes}'
```

### Services restricted to LAN + tailnet

Vaultwarden (`bitwarden.`), Audioserve (`booksonic.`) and Home Assistant
(`homeassistant.`) are served by the external nginx under
their public `nkontur.com` names and are reachable over Tailscale through the
`10.2.0.0/16` subnet route. Tailnet split DNS sends `nkontur.com` queries to Pi-hole,
which answers every `*.nkontur.com` name with the external nginx address, so clients
keep their existing server URLs and the existing certificate. This was chosen over
`tailscale serve` or a listener on the router's tailnet address because it needs no new
names, certificates or client reconfiguration.

Nextcloud, Plex, the blog, the `nkontur.com` site and the Telegram webhook (already
limited to Telegram's address ranges) stay public. The nginx `allow 10.0.0.0/8;
allow 100.64.0.0/10; deny all;` restriction and the removal of unused port forwards
were applied once client devices were confirmed working over Tailscale.

Off-tailnet clients get `403` from those vhosts. Hairpinned LAN clients (via the WAN
address) keep their real 10.x source and are allowed; the guest VLAN has no
hairpin and no access. The IoT VLAN hairpins too (for Plex), so the Vaultwarden and
Audioserve vhosts deny `10.6.0.0/16` explicitly; IoT clients reach Home Assistant
through `iot_nginx`.

---

## Mullvad VPN Egress

### Purpose

Privacy-sensitive traffic (torrents, general browsing from internal/IoT) exits via Mullvad VPN rather than the home WAN IP.

### Configuration

**Interface:** `us-chi-wg-201` (Chicago endpoint)

**Route Table 252:**
```
# From /etc/iproute2/rt_tables
252     mullvad
```

**Policy Routing (netplan):**
```yaml
bond0:
  routing-policy:
  - from: 0.0.0.0/0
    table: 252
    priority: 30000
    mark: 1        # Traffic marked 0x1 uses table 252
  routes:
  - to: 0.0.0.0/0
    table: 252
    metric: 1
    type: prohibit  # Kill switch: block if VPN down
```

### Which Traffic Uses Mullvad?

| Source | Destination | Egress |
|--------|-------------|--------|
| VLAN 2 (external) | Internet | Direct WAN |
| VLAN 3 (internal) | Internet | Mullvad VPN |
| VLAN 4 (mgmt) | Internet | Direct WAN |
| VLAN 5 (guest) | Internet | Direct WAN |
| VLAN 6 (iot) | Internet | Mullvad VPN |
| VLAN 7 | Internet | Mullvad VPN |

VLAN 3 exceptions: excel-vm goes direct to the WAN, and Home Assistant goes
direct to the WAN for the hosts in ipset `wan_bypass_ha` only (list:
`networking/iptables/wan-bypass-ha.hosts`, refreshed every minute by
`wan-bypass-update.timer`). To add a host, add its exact name to that file
(see docs/FIREWALL.md, "WAN bypass for Home Assistant").

### Port Forwarding via Mullvad

Deluge uses Mullvad's port forwarding for incoming torrent connections:

```
Mullvad VPN
     │ (port 62941)
     ▼ DNAT
┌───────────────────┐
│  Deluge           │
│  (10.3.32.3)      │
└───────────────────┘
```

---

## Physical Network

### Router Host Interfaces

```
┌─────────────────────────────────────────────────────────────┐
│                      Router Host                             │
│                                                              │
│  enx6c1ff76b2ec9  ─── WAN (DHCP from ISP)                   │
│                                                              │
│  enp2s0f1         ─── Direct link (10.100.0.2/24)           │
│                                                              │
│  bond0            ─── LACP bond to managed switches          │
│   ├── enp4s0f0                                               │
│   └── enp4s0f1                                               │
│        │                                                     │
│        ├── bond0.2 (VLAN 2) ─── 10.2.0.1                    │
│        ├── bond0.3 (VLAN 3) ─── 10.3.0.1                    │
│        ├── bond0.4 (VLAN 4) ─── 10.4.0.1                    │
│        ├── bond0.5 (VLAN 5) ─── 10.5.0.1                    │
│        ├── bond0.6 (VLAN 6) ─── 10.6.0.1                    │
│        └── bond0.7 (VLAN 7) ─── 10.7.0.1                    │
└─────────────────────────────────────────────────────────────┘
```

### Macvlan Shim Interfaces

Docker macvlan networks can't communicate with the host by default. Shim interfaces solve this:

```
# Each VLAN has a shim for host ↔ container communication
vlan2-shim ─── Allows router to reach VLAN 2 containers
vlan3-shim ─── Allows router to reach VLAN 3 containers
vlan4-shim ─── Allows router to reach VLAN 4 containers
vlan5-shim ─── Allows router to reach VLAN 5 containers
vlan6-shim ─── Allows router to reach VLAN 6 containers
```

---

## DNS Configuration

### PiHole (10.3.32.2)

Primary DNS (via DHCP) for VLAN 3 (internal) and VLAN 4 (mgmt), and the
upstream of iot-dns for VLAN 6 (iot, [IoT resolver](#iot-resolver)):
- Ad-blocking
- Local DNS entries via `custom.list`
- Custom DHCP/DNS overrides via `custom.conf`

### Fallback DNS

- 1.1.1.1 (Cloudflare)
- 8.8.8.8 (Google)

### IoT resolver

**Requirement:** devices on the IoT VLAN must not learn internal DNS names.
Pi-hole answers every `*.nkontur.com` name with an internal address
(`pihole_dns_hosts`, the `address=/.../` wildcards in docker/pihole/custom.conf),
serves the `lan` domain and answers private PTR lookups from its host records,
so IoT devices do not ask Pi-hole directly.

**iot-dns** (`iot_dns_ip`, 10.6.32.10, dnsmasq; docker/iot-dns/dnsmasq.conf):

- forwards every query to Pi-hole, so its blocklists apply, with EDNS Client
  Subnet (`add-subnet=32`): Pi-hole (`dns.EDNS0ECS`) logs the real device;
- answers locally with NXDOMAIN, never forwarded: `nkontur.com` and every name
  below it, `lan`, `pi.hole`, `local`, `home.arpa`, `internal`, unqualified
  names, and PTR lookups of private ranges (RFC 1918, CGNAT/Tailscale,
  link-local, ULA);
- no cache (every query reaches Pi-hole's log).

**Exceptions:** none. In the November 2026 review (Pi-hole query log, iot_nginx
access logs back to 2022, device configs) no IoT device resolved an internal
name it needs: the Apple TV's `lb._dns-sd._udp` and `_aaplcache` browse
queries under `lab.nkontur.com` are optional discovery, and the last
`*.iot.lab.nkontur.com` client that was not a Pi (a wall tablet with the Home
Assistant app) was seen in April 2024. Devices are configured by IP (SLZB,
weather station upload, cameras for Frigate) or reached from containers. To
allow a name, add a more specific `server=` line, which wins over the
`local=` zone, for example
`server=/homeassistant.iot.lab.nkontur.com/{{ pihole_ip }}`.

**Not IoT devices for this purpose:**

- containers on the iot docker network (Home Assistant, Frigate's peers,
  AirPlay receivers, petlibro-camera, ...) use Docker's embedded DNS and reach
  Pi-hole from `vlan6-shim`; nothing changes for them;
- the zwave and satellite-2 Pis are managed hosts that need internal names
  (`loki.iot.lab.nkontur.com`, their own names, Vault): their dhcpd host
  entries hand out Pi-hole, and the firewall lets them reach it.

**Enforcement** (docs/FIREWALL.md, "IoT DNS"): DHCP for VLAN 6 hands out only
`iot_dns_ip`; the router redirects any other DNS from VLAN 6 devices
(by source address, not interface), whether to Pi-hole, 1.1.1.1 or a hardcoded 8.8.8.8, to iot-dns, drops
everything else from them to Pi-hole, and refuses DNS over TLS/QUIC (853).

**Limits:**

- DNS over HTTPS to a public resolver looks like any HTTPS and is not
  blocked; a device with built-in DoH bypasses iot-dns (and Pi-hole).
- Devices that use hardcoded IPs (the Denon's and Apple TV's NTP, for
  example) do not need DNS at all; this only governs names.
- The DHCP domain name is still `lab.nkontur.com` (global option), so
  devices know the zone name, but every name in it is NXDOMAIN.
- If iot-dns is down, IoT devices cannot resolve anything (no fallback, by
  design). Its healthcheck and `inventory/dependencies.yml` (`iot_resolver`)
  cover it.

### Local Domain

All services use `*.lab.nkontur.com` for internal DNS.

### Split-horizon caveat (macOS hosts)

Public DNS answers `*.lab.nkontur.com` with the WAN IP; only
PiHole returns the internal address. Linux hosts query PiHole first and stop
there, but macOS `mDNSResponder` queries every configured resolver in parallel
and takes the first answer, so the 1.1.1.1 fallback regularly wins and
`getaddrinfo` returns the WAN IP. `dig` looks correct because it talks to
nameserver[0] directly, which makes this easy to misdiagnose.

Consequence: on the Mac Mini, connections to internal services by hostname hit
the WAN IP and fail immediately with `ECONNREFUSED` (errno 61 on macOS) rather
than timing out. Ansible plays targeting `macmini` should address internal
services by IP. `vault_addr` is pinned to `https://{{ vault_ip }}:8200` in
`ansible/inventory.yml` for exactly this reason.

---

## DHCP Configuration

ISC DHCP server runs on the router, serving:

| VLAN | Range | DNS |
|------|-------|-----|
| 3 (internal) | 10.3.64.0 - 10.3.127.255 | PiHole, 1.1.1.1 |
| 4 (mgmt) | 10.4.64.0 - 10.4.127.255 | PiHole, 1.1.1.1 |
| 5 (guest) | 10.5.64.0 - 10.5.127.255 | 1.1.1.1, 8.8.8.8 |
| 6 (iot) | 10.6.64.0 - 10.6.127.255 | iot-dns only (the zwave and satellite-2 Pis: PiHole) |
| 7 | 10.7.64.0 - 10.7.127.255 | 1.1.1.1 |

Lease times: 12 h default / 24 h max (`default-lease-time 43200`,
`max-lease-time 86400`) on all subnets except guest (VLAN 5), which uses
4 h / 8 h for its transient clients. Clients renew at half the lease, so a
dhcpd outage of up to ~6 h (2 h on guest) does not expire any lease.

Static reservations are defined for critical devices (see DHCP config).

---

## Satellite Nodes

Raspberry Pi satellites extend the network:

### zwave.lab.nkontur.com (10.6.128.6)
- Z-Wave controller (`zwavejs2mqtt`)
- Snapclient (movie room audio; disabled until its USB sound card is reassigned)

### satellite-2.lab.nkontur.com (10.6.128.11)
- Document scanner

Zigbee uses a network coordinator (10.6.128.20); `zigbee2mqtt` runs on the router.

---

## Security Boundaries

```
┌─────────────────────────────────────────────────────────────────────────┐
│                            TRUSTED ZONE                                  │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │  VLAN 4 (Management)                                             │    │
│  │  - Full access to all VLANs                                      │    │
│  │  - SSH access everywhere                                         │    │
│  └─────────────────────────────────────────────────────────────────┘    │
│                                                                          │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │  Tailscale (tailscale0)                                          │    │
│  │  - Subnet router for 10.2/10.3/10.4/10.6                         │    │
│  │  - Tailnet ACLs control access                                   │    │
│  └─────────────────────────────────────────────────────────────────┘    │
└─────────────────────────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────────────────┐
│                         SEMI-TRUSTED ZONE                                │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │  VLAN 3 (Internal)                                               │    │
│  │  - Lab services, no direct internet exposure                     │    │
│  │  - Egress via Mullvad VPN                                        │    │
│  └─────────────────────────────────────────────────────────────────┘    │
│                                                                          │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │  VLAN 6 (IoT)                                                    │    │
│  │  - DNS via iot-dns only (internal names NXDOMAIN)                │    │
│  │  - Pis (zwave, satellite-2) can reach Vault (8200)               │    │
│  │  - Egress via Mullvad VPN                                        │    │
│  └─────────────────────────────────────────────────────────────────┘    │
└─────────────────────────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────────────────┐
│                           UNTRUSTED ZONE                                 │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │  VLAN 5 (Guest)                                                  │    │
│  │  - Internet access only                                          │    │
│  │  - Isolated from internal networks                               │    │
│  └─────────────────────────────────────────────────────────────────┘    │
│                                                                          │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │  VLAN 2 (External)                                               │    │
│  │  - Exposed to internet                                           │    │
│  │  - Direct WAN egress (no VPN)                                    │    │
│  └─────────────────────────────────────────────────────────────────┘    │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Quick Reference

### IP Cheat Sheet

| Purpose | IP |
|---------|----|
| External nginx | 10.2.32.1 |
| Internal nginx | 10.3.32.1 |
| PiHole DNS | 10.3.32.2 |
| Deluge | 10.3.32.3 |
| IoT nginx | 10.6.32.5 |
| Snapserver | 10.6.32.2 |
| MQTT broker | 10.6.32.3 |

### Port Reference

| Port | Protocol | Service |
|------|----------|---------|
| 22 | TCP | SSH |
| 443 | TCP | HTTPS (nginx) |
| 41641 | UDP | Tailscale |
| 8883 | TCP | MQTT (TLS) |
| 32400 | TCP | Plex |
| 8123 | TCP | Home Assistant |
