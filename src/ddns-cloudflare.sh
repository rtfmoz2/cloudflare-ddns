#!/bin/bash
# This script updates a Cloudflare DNS record with the current public IP address if it has changed.
# It asks the zone's Cloudflare name server what address the record holds now and compares it with
# the current public address. If they differ it looks up the DNS record ID and uses this to update
# the record with the new IP address.
# Exits with a 1 status code if the address has changed and the DNS record has been updated.
# Exits with a 0 status code if the address has not changed
set -e

# You must set the following environment variables below to run this script
export ZONE_ID=""
export CLOUDFLARE_API_KEY=""
export DNS_HOST_NAME=""      # use @ for the domain itself
export DNS_DOMAIN_NAME=""
export AUTH_NS=""            # one of your zone's Cloudflare name servers, e.g. name.ns.cloudflare.com

# you do not need to change anything below this line. If you want to contribute see Contributing in the README.md

# check if required environment variables are set
if [ -z "$ZONE_ID" ] || [ -z "$CLOUDFLARE_API_KEY" ] || [ -z "$DNS_HOST_NAME" ] || [ -z "$DNS_DOMAIN_NAME" ] || [ -z "$AUTH_NS" ]; then
  echo "ERROR: Required environment variables are not set. Please set ZONE_ID, CLOUDFLARE_API_KEY, DNS_HOST_NAME, DNS_DOMAIN_NAME and AUTH_NS."
  exit 1
fi

# the full name of the record; @ means the domain itself
if [ "$DNS_HOST_NAME" = "@" ]; then
  FQDN="$DNS_DOMAIN_NAME"
else
  FQDN="$DNS_HOST_NAME.$DNS_DOMAIN_NAME"
fi

# get the address the record holds now, from the zone's own name server
# (no local file: a failed update is retried on the next run, and a reboot changes nothing)
DNS_IP=$(nslookup "$FQDN" "$AUTH_NS" | awk '/^Address: / && !/#/ { print $2; exit }')

# get the current IP address from Cloudflare
CURRENT_IP=$(curl -s http://cloudflare.com/cdn-cgi/trace | awk -F'=' '/ip=/ { print $2 }')

# check if the current IP is different from the address in DNS
if [ "$CURRENT_IP" != "$DNS_IP" ]; then

  # get the DNS record list for the domain
  curl -s -o "/tmp/idresult" "https://api.cloudflare.com/client/v4/zones/$ZONE_ID/dns_records" \
    --header 'Authorization: Bearer '"$CLOUDFLARE_API_KEY"
  RESULT=$(jq .success /tmp/idresult)
  if [ "$RESULT" = "true" ]; then
    # get the ID of the A record with this name
    DNS_RECORD_ID=$(jq -r --arg name "$FQDN" '.result[] | select(.name == $name and .type == "A") | .id' /tmp/idresult)
  else
    echo "ERROR: Failed to get DNS record ID from Cloudflare. Diagnostic information below..."
    cat /tmp/idresult
    exit 1
  fi
  RESULT=""

  if [ -z "$DNS_RECORD_ID" ]; then
    echo "ERROR: No A record found for $FQDN. Create it first (see docs/pre-install.md)."
    exit 1
  fi

  # update the DNS record with the new IP address
  curl -s -o "/tmp/dnsrequest" "https://api.cloudflare.com/client/v4/zones/$ZONE_ID/dns_records/$DNS_RECORD_ID" --request PUT \
    --header 'Authorization: Bearer '"$CLOUDFLARE_API_KEY" \
    --data '{
          "name": "'"$FQDN"'",
          "ttl": 3600,
          "type": "A",
          "comment": "'"Updated by $HOSTNAME on $(date)"'",
          "content": "'"$CURRENT_IP"'",
          "proxied": false
        }'
  RESULT=$(jq .success /tmp/dnsrequest)
  if [ "$RESULT" = "true" ]; then
    echo "SUCCESS: IP address changed from $DNS_IP to $CURRENT_IP"
  else
    echo "ERROR: Failed to update DNS record from $DNS_IP to $CURRENT_IP. Diagnostic information below..."
    cat /tmp/dnsrequest
  fi
  exit 1

else
  exit 0
fi
