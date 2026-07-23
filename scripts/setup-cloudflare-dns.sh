#!/usr/bin/env bash
#
# setup-cloudflare-dns.sh — full-auto: create/update the proxied A record that
# points your domain at the VPS, and set SSL mode to Full (strict). The "agent
# does everything" path from references/domain-cloudflare.md.
#
# Prereq: the domain is already an ACTIVE zone in your Cloudflare account (its
# registrar nameservers point at Cloudflare). This script does NOT do the
# nameserver step — that happens at your registrar and can't be scripted.
#
# SECURITY: reads a scoped Cloudflare API token from a mode-0600 file so it never
# lands in shell history / argv / tool-call logs. Create the token with the
# "Edit zone DNS" template scoped to just this zone, then:
#     umask 077; cat > /tmp/cf.txt      # paste the token, then Ctrl-D
# and shred it after:  shred -u /tmp/cf.txt

set -euo pipefail

# ============================ CONFIG (EDIT ME) ==============================
TOKEN_FILE="/tmp/cf.txt"               # file containing ONLY the CF API token
ZONE="example.com"                     # the zone (registrable domain) in Cloudflare
RECORD_NAME="example.com"              # "example.com" for apex, "app.example.com" for a subdomain
ORIGIN_IP="203.0.113.10"               # your VPS public IPv4 (hcloud server list)
PROXIED="true"                         # true = orange cloud (hides origin, adds WAF/TLS)
SSL_MODE="strict"                      # Full (strict); do NOT use "flexible"
# ===========================================================================

if [[ ! -f "${TOKEN_FILE}" ]]; then
  echo "!! Token file ${TOKEN_FILE} not found. Create it with:" >&2
  echo "     umask 077; cat > ${TOKEN_FILE}   # paste the CF token, then Ctrl-D" >&2
  exit 1
fi
TOKEN="$(tr -d ' \t\n\r' < "${TOKEN_FILE}")"
API="https://api.cloudflare.com/client/v4"
cf() { curl -fsS -H "Authorization: Bearer ${TOKEN}" -H "Content-Type: application/json" "$@"; }

echo ">> Looking up zone id for ${ZONE}"
ZONE_ID="$(cf "${API}/zones?name=${ZONE}" | grep -o '"id":"[a-f0-9]\{32\}"' | head -n1 | cut -d'"' -f4)"
if [[ -z "${ZONE_ID}" ]]; then
  echo "!! Zone ${ZONE} not found on this account (is it Active?)." >&2
  exit 1
fi
echo "   zone: ${ZONE_ID}"

RECORD="{\"type\":\"A\",\"name\":\"${RECORD_NAME}\",\"content\":\"${ORIGIN_IP}\",\"proxied\":${PROXIED},\"ttl\":1}"

echo ">> Checking for an existing A record on ${RECORD_NAME}"
REC_ID="$(cf "${API}/zones/${ZONE_ID}/dns_records?type=A&name=${RECORD_NAME}" \
  | grep -o '"id":"[a-f0-9]\{32\}"' | head -n1 | cut -d'"' -f4 || true)"

if [[ -n "${REC_ID}" ]]; then
  echo ">> Updating existing record ${REC_ID}"
  cf -X PUT "${API}/zones/${ZONE_ID}/dns_records/${REC_ID}" --data "${RECORD}" >/dev/null
else
  echo ">> Creating A record ${RECORD_NAME} -> ${ORIGIN_IP} (proxied=${PROXIED})"
  cf -X POST "${API}/zones/${ZONE_ID}/dns_records" --data "${RECORD}" >/dev/null
fi

echo ">> Setting SSL mode to ${SSL_MODE} (Full strict)"
cf -X PATCH "${API}/zones/${ZONE_ID}/settings/ssl" --data "{\"value\":\"${SSL_MODE}\"}" >/dev/null

echo
echo "================================================================================"
echo " DNS set: ${RECORD_NAME} -> ${ORIGIN_IP} (proxied=${PROXIED}), SSL=${SSL_MODE}."
echo " Verify:  dig +short ${RECORD_NAME}   # should show Cloudflare IPs, not ${ORIGIN_IP}"
echo "          curl -I https://${RECORD_NAME}   # once Caddy has a cert"
echo " Then:    shred -u ${TOKEN_FILE}"
echo " Then lock the origin to Cloudflare only: set CLOUDFLARE_ONLY_443=true in"
echo " scripts/lock-down-tailscale.sh and run it on the box."
echo "================================================================================"
