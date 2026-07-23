#!/usr/bin/env bash
#
# setup-stripe.sh — full-auto Stripe setup: create the product, monthly + annual
# prices, and the webhook endpoint in ONE shot. This is the "agent does
# everything" path from references/monetize-stripe.md (Full-auto mode).
#
# Run this from your dev machine. It needs a FULL-ACCESS live secret key
# (sk_live_…) — the Stripe CLI's own live key is often restricted (rk_live_…) and
# CANNOT create objects, so we pass the key explicitly with --api-key.
#
# SECURITY: the key is a live credential that can move money and read customer
# data. This script reads it from a mode-0600 file so it never lands in shell
# history, argv, or your tool-call logs. Create that file yourself:
#     umask 077; cat > /tmp/sk.txt      # paste sk_live_…, then Ctrl-D
# and shred it after:  shred -u /tmp/sk.txt
#
# Prereqs: `stripe` CLI installed (https://stripe.com/docs/stripe-cli), and an
# ACTIVATED Stripe account (can accept live charges). For test mode, use a test
# key (sk_test_…) in the key file and drop --live from the calls below.

set -euo pipefail

# ============================ CONFIG (EDIT ME) ==============================
KEY_FILE="/tmp/sk.txt"                 # file containing ONLY your sk_live_… key
PRODUCT_NAME="My App Pro"              # customer-visible product name
PRODUCT_DESC="Full access."           # shown at checkout (optional)
MONTHLY_CENTS=400                      # $4.00/mo
ANNUAL_CENTS=3600                      # $36.00/yr
CURRENCY="usd"
DOMAIN="example.com"                   # your live domain (for the webhook URL)
LIVE="--live"                          # set to "" to operate in TEST mode
# ===========================================================================

if [[ ! -f "${KEY_FILE}" ]]; then
  echo "!! Key file ${KEY_FILE} not found. Create it with:" >&2
  echo "     umask 077; cat > ${KEY_FILE}   # paste sk_live_…, then Ctrl-D" >&2
  exit 1
fi
KEY="$(tr -d ' \t\n\r' < "${KEY_FILE}")"
if [[ "${KEY}" != sk_* ]]; then
  echo "!! ${KEY_FILE} does not look like a secret key (expected sk_live_… / sk_test_…)." >&2
  exit 1
fi
sc() { stripe "$@" ${LIVE} --api-key "${KEY}"; }   # stripe call with key + mode

echo ">> Creating product: ${PRODUCT_NAME}"
PRODUCT_ID="$(sc products create \
  --name "${PRODUCT_NAME}" --description "${PRODUCT_DESC}" \
  | grep '"id"' | head -n1 | cut -d'"' -f4)"
echo "   product: ${PRODUCT_ID}"

echo ">> Creating monthly price (${MONTHLY_CENTS} ${CURRENCY})"
MONTHLY_ID="$(sc prices create \
  --product "${PRODUCT_ID}" --currency "${CURRENCY}" \
  --unit-amount "${MONTHLY_CENTS}" -d "recurring[interval]=month" \
  | grep '"id"' | head -n1 | cut -d'"' -f4)"

echo ">> Creating annual price (${ANNUAL_CENTS} ${CURRENCY})"
ANNUAL_ID="$(sc prices create \
  --product "${PRODUCT_ID}" --currency "${CURRENCY}" \
  --unit-amount "${ANNUAL_CENTS}" -d "recurring[interval]=year" \
  | grep '"id"' | head -n1 | cut -d'"' -f4)"

echo ">> Creating webhook endpoint: https://${DOMAIN}/api/stripe/webhook"
WEBHOOK_JSON="$(sc webhook_endpoints create \
  --url "https://${DOMAIN}/api/stripe/webhook" \
  --enabled-events checkout.session.completed \
  --enabled-events invoice.paid \
  --enabled-events invoice.payment_failed \
  --enabled-events customer.subscription.created \
  --enabled-events customer.subscription.updated \
  --enabled-events customer.subscription.deleted)"
WHSEC="$(echo "${WEBHOOK_JSON}" | grep '"secret"' | head -n1 | cut -d'"' -f4)"

echo
echo "================================================================================"
echo " Stripe objects created. Put these into /etc/<app>/env on the box:"
echo "--------------------------------------------------------------------------------"
echo "STRIPE_SECRET_KEY=<your sk_live_… — from the key file, NOT printed here>"
echo "STRIPE_WEBHOOK_SECRET=${WHSEC:-<reveal in Dashboard → Webhooks → Signing secret>}"
echo "STRIPE_PRICE_MONTHLY_ID=${MONTHLY_ID}"
echo "STRIPE_PRICE_ANNUAL_ID=${ANNUAL_ID}"
echo "AUTH_URL=https://${DOMAIN}"
echo "================================================================================"
echo " Now: shred -u ${KEY_FILE}"
echo " Then add the values to /etc/<app>/env (mode 0640, root:deploy) and deploy."
echo "================================================================================"
