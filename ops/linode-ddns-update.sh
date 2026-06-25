#!/usr/bin/env bash
set -euo pipefail

: "${LINODE_TOKEN:?Set LINODE_TOKEN}"
: "${LINODE_DOMAIN:=lightcat.org}"
: "${LINODE_RECORD_NAME:=n3l}"
: "${LINODE_RECORD_TYPE:=A}"

LINODE_API="${LINODE_API:-https://api.linode.com/v4}"
LINODE_TTL="${LINODE_TTL:-300}"
LINODE_CREATE_MISSING="${LINODE_CREATE_MISSING:-1}"
IP_SOURCE="${IP_SOURCE:-https://api.ipify.org}"

current_ip="$(curl -4fsS "$IP_SOURCE")"
record_name="${LINODE_RECORD_NAME%.$LINODE_DOMAIN}"

api_get() {
  curl -fsS \
    -H "Authorization: Bearer $LINODE_TOKEN" \
    -H "Accept: application/json" \
    "$@"
}

record_payload() {
  jq -n \
    --arg name "$record_name" \
    --arg type "$LINODE_RECORD_TYPE" \
    --arg target "$current_ip" \
    --argjson ttl "$LINODE_TTL" \
    '{name: $name, type: $type, target: $target, ttl_sec: $ttl}'
}

domain_json="$(api_get "$LINODE_API/domains?page_size=500")"
domain_id="$(printf '%s' "$domain_json" | jq -r --arg domain "$LINODE_DOMAIN" '.data[] | select(.domain == $domain) | .id' | head -n 1)"

if [ -z "$domain_id" ] || [ "$domain_id" = "null" ]; then
  printf 'Linode domain not found: %s\n' "$LINODE_DOMAIN" >&2
  exit 1
fi

records_json="$(api_get "$LINODE_API/domains/$domain_id/records?page_size=500")"
record_json="$(printf '%s' "$records_json" | jq -c --arg name "$record_name" --arg fqdn "$LINODE_RECORD_NAME" --arg type "$LINODE_RECORD_TYPE" '.data[] | select((.name == $name or .name == $fqdn) and .type == $type)' | head -n 1)"

if [ -z "$record_json" ]; then
  if [ "$LINODE_CREATE_MISSING" != "1" ]; then
    printf 'Linode record not found: %s %s in %s\n' "$LINODE_RECORD_TYPE" "$record_name" "$LINODE_DOMAIN" >&2
    exit 1
  fi

  created="$(curl -fsS \
    -X POST \
    -H "Authorization: Bearer $LINODE_TOKEN" \
    -H "Content-Type: application/json" \
    -H "Accept: application/json" \
    --data "$(record_payload)" \
    "$LINODE_API/domains/$domain_id/records")"

  new_target="$(printf '%s' "$created" | jq -r '.target')"
  if [ "$new_target" != "$current_ip" ]; then
    printf 'Linode create returned unexpected target: %s\n' "$new_target" >&2
    exit 1
  fi

  printf 'created %s.%s -> %s\n' "$record_name" "$LINODE_DOMAIN" "$new_target"
  exit 0
fi

record_id="$(printf '%s' "$record_json" | jq -r '.id')"
old_target="$(printf '%s' "$record_json" | jq -r '.target')"

if [ "$old_target" = "$current_ip" ]; then
  printf 'nochg %s\n' "$current_ip"
  exit 0
fi

updated="$(curl -fsS \
  -X PUT \
  -H "Authorization: Bearer $LINODE_TOKEN" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json" \
  --data "$(record_payload)" \
  "$LINODE_API/domains/$domain_id/records/$record_id")"

new_target="$(printf '%s' "$updated" | jq -r '.target')"

if [ "$new_target" != "$current_ip" ]; then
  printf 'Linode update returned unexpected target: %s\n' "$new_target" >&2
  exit 1
fi

printf 'good %s -> %s\n' "$old_target" "$new_target"
