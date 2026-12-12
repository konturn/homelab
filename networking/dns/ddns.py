import os
import sys
import argparse
import ipaddress
import logging
import subprocess

import requests

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S",
)
log = logging.getLogger("ddns")

parser = argparse.ArgumentParser(description="Update Cloudflare DNS A records to current public IP")
parser.add_argument('-d', '--domain', type=str, required=True,
                    help='The domain to update DNS records for')
parser.add_argument('-k', '--key', type=str, default=None,
                    help='Cloudflare API token (prefer CLOUDFLARE_API_KEY env var)')
parser.add_argument('-e', '--email', type=str, default=None,
                    help='Cloudflare account email (prefer CLOUDFLARE_EMAIL env var)')
parser.add_argument('-z', '--zone_id', type=str, default=None,
                    help='Cloudflare zone ID (prefer CLOUDFLARE_ZONE_ID env var)')
parser.add_argument('-r', '--rrhost', type=str, nargs='+', required=True,
                    help='Host prefixes to update (use "" for bare domain, "*" for wildcard)')
parser.add_argument('-p', '--placeholder', type=str, nargs='*', default=[],
                    help='Host prefixes that must exist as a TXT record (created if '
                         'missing). A record at e.g. "lab" keeps the "*" wildcard '
                         'from answering for names below lab.<domain>, which are '
                         'served by the internal resolver only.')
parser.add_argument('-i', '--interface', type=str, default=None,
                    help='WAN interface. Its IPv4 address is used when it is a public '
                         'address; the echo service is only a fallback (e.g. CGNAT).')
parser.add_argument('-v', '--verbose', action='store_true',
                    help='Enable debug logging')
args = parser.parse_args()

if args.verbose:
    log.setLevel(logging.DEBUG)

domain = args.domain
key = args.key or os.environ.get('CLOUDFLARE_API_KEY')
email = args.email or os.environ.get('CLOUDFLARE_EMAIL')
zone_id = args.zone_id or os.environ.get('CLOUDFLARE_ZONE_ID')

if not key:
    log.error("Cloudflare API key not provided. Set CLOUDFLARE_API_KEY env var or use -k flag.")
    sys.exit(1)
if not email:
    log.error("Cloudflare email not provided. Set CLOUDFLARE_EMAIL env var or use -e flag.")
    sys.exit(1)
if not zone_id:
    log.error("Cloudflare zone ID not provided. Set CLOUDFLARE_ZONE_ID env var or use -z flag.")
    sys.exit(1)

rrhost = args.rrhost
log.info("Hosts to update: %s (domain: %s)", rrhost, domain)


def public_ipv4(text):
    """Return text as a public unicast IPv4 address string, or None."""
    try:
        ip = ipaddress.IPv4Address(text.strip())
    except ValueError:
        return None
    if not ip.is_global or ip.is_multicast or ip.is_reserved:
        return None
    return str(ip)


def interface_ipv4(iface):
    """Public IPv4 addresses on iface, from `ip -4 -o addr show dev iface`."""
    try:
        out = subprocess.run(['/sbin/ip', '-4', '-o', 'addr', 'show', 'dev', iface],
                             capture_output=True, text=True, timeout=10, check=True).stdout
    except (OSError, subprocess.SubprocessError) as e:
        log.warning("Could not read addresses of %s: %s", iface, e)
        return []
    found = []
    for line in out.splitlines():
        fields = line.split()
        if 'inet' in fields:
            addr = public_ipv4(fields[fields.index('inet') + 1].split('/')[0])
            if addr:
                found.append(addr)
    return found


# Current public IP. The WAN interface address is authoritative when it is
# public; the echo service is a fallback, and its answer is only accepted if
# it is a public unicast IPv4 address.
wan_ips = interface_ipv4(args.interface) if args.interface else []
echo_ip = None
try:
    echo_raw = requests.get('https://ifconfig.me', timeout=10).text
    echo_ip = public_ipv4(echo_raw)
    if echo_ip is None:
        log.warning("Echo service returned something that is not a public IPv4 address: %r",
                    echo_raw[:64])
except requests.RequestException as e:
    log.warning("Echo service lookup failed: %s", e)

if len(wan_ips) == 1:
    my_ip = wan_ips[0]
    if echo_ip and echo_ip != my_ip:
        log.warning("Echo service says %s, %s says %s; using the interface address",
                    echo_ip, args.interface, my_ip)
elif len(wan_ips) > 1:
    log.error("More than one public IPv4 address on %s: %s; not updating", args.interface, wan_ips)
    sys.exit(1)
elif echo_ip:
    my_ip = echo_ip
else:
    log.error("No public IPv4 address from the interface or the echo service; not updating")
    sys.exit(1)

log.info("Current public IP: %s", my_ip)

# Get DNS records from Cloudflare
headers = {
    'Authorization': "Bearer " + key,
    'Content-Type': 'application/json',
}

list_url = f'https://api.cloudflare.com/client/v4/zones/{zone_id}/dns_records?type=A&per_page=100'
response = requests.get(list_url, headers=headers, timeout=15)
if response.status_code != 200:
    log.error("Failed to list DNS records (HTTP %d): %s", response.status_code, response.text)
    sys.exit(1)

dns_records = response.json()['result']
log.info("Found %d A records in zone", len(dns_records))
log.debug("A records: %s", [r['name'] for r in dns_records])

updated = 0
skipped = 0
errors = 0

for host in rrhost:
    # Build the FQDN we're looking for
    # "@" is an alias for the bare domain (avoids shell quoting issues with "")
    if host == '' or host == '@':
        target_fqdn = domain
    else:
        target_fqdn = f"{host}.{domain}"

    matched = False
    for record in dns_records:
        if record['name'] == target_fqdn:
            matched = True
            old_ip = record['content']

            if old_ip == my_ip:
                log.info("SKIP %s — already %s", target_fqdn, my_ip)
                skipped += 1
                continue

            log.info("UPDATE %s — %s -> %s", target_fqdn, old_ip, my_ip)
            update_url = f"https://api.cloudflare.com/client/v4/zones/{zone_id}/dns_records/{record['id']}"
            data = {
                'type': 'A',
                'name': target_fqdn,
                'content': my_ip,
                'ttl': 7200,
            }
            resp = requests.put(update_url, headers=headers, json=data, timeout=15)
            if resp.status_code != 200:
                log.error("FAIL %s (HTTP %d): %s", target_fqdn, resp.status_code, resp.text)
                errors += 1
            else:
                log.info("OK %s updated", target_fqdn)
                updated += 1

    if not matched:
        log.warning("NO MATCH for host=%r (expected A record: %s)", host, target_fqdn)

PLACEHOLDER_TXT = "internal zone - resolved on the LAN only"
for host in args.placeholder:
    fqdn = f"{host}.{domain}"
    url = f'https://api.cloudflare.com/client/v4/zones/{zone_id}/dns_records'
    resp = requests.get(url, headers=headers, params={'name': fqdn}, timeout=15)
    if resp.status_code != 200:
        log.error("FAIL listing %s (HTTP %d): %s", fqdn, resp.status_code, resp.text)
        errors += 1
        continue
    if resp.json()['result']:
        log.info("SKIP placeholder %s — record exists", fqdn)
        continue
    data = {'type': 'TXT', 'name': fqdn, 'content': f'"{PLACEHOLDER_TXT}"', 'ttl': 3600}
    resp = requests.post(url, headers=headers, json=data, timeout=15)
    if resp.status_code != 200:
        log.error("FAIL creating placeholder %s (HTTP %d): %s", fqdn, resp.status_code, resp.text)
        errors += 1
    else:
        log.info("OK placeholder TXT %s created", fqdn)

log.info("Done: %d updated, %d skipped (already current), %d errors", updated, skipped, errors)

if errors:
    sys.exit(1)
