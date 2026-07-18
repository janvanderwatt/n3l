#!/usr/bin/env bash
set -euo pipefail

: "${PORKBUN_API_KEY:?Set PORKBUN_API_KEY}"
: "${PORKBUN_SECRET_API_KEY:?Set PORKBUN_SECRET_API_KEY}"
: "${PORKBUN_DOMAIN:?Set PORKBUN_DOMAIN}"
: "${PORKBUN_RECORD_TYPE:=A}"
: "${PORKBUN_TTL:=600}"

if [ "$PORKBUN_RECORD_TYPE" != "A" ]; then
  echo "unsupported record type: $PORKBUN_RECORD_TYPE" >&2
  exit 1
fi

base="https://api.porkbun.com/api/json/v3"
payload="{\"apikey\":\"$PORKBUN_API_KEY\",\"secretapikey\":\"$PORKBUN_SECRET_API_KEY\"}"

ping_json="$(curl -fsS -H 'Content-Type: application/json' -d "$payload" "$base/ping")"
current_ip="$(printf '%s' "$ping_json" | jq -r '.yourIp // empty')"
if [ -z "$current_ip" ]; then
  echo "failed to resolve current public IP from Porkbun ping" >&2
  exit 1
fi

record_specs="${PORKBUN_RECORD_NAMES:-}"
if [ -z "$record_specs" ]; then
  record_specs="${PORKBUN_RECORD_NAME:-*}"
fi

records_json="$(curl -fsS -H 'Content-Type: application/json' -d "$payload" "$base/dns/retrieve/$PORKBUN_DOMAIN")"
status="$(printf '%s' "$records_json" | jq -r '.status // empty')"
if [ "$status" != "SUCCESS" ]; then
  echo "retrieve failed: $status" >&2
  exit 1
fi

had_change=0
had_nochg=0

IFS=',' read -r -a targets <<< "$record_specs"
for raw in "${targets[@]}"; do
  name="$(printf '%s' "$raw" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')"
  [ -n "$name" ] || continue

  # Porkbun uses an empty name for the apex record.
  if [ "$name" = "@" ] || [ "$name" = "$PORKBUN_DOMAIN" ]; then
    name_short=""
    name_fqdn="$PORKBUN_DOMAIN"
    out_name="$PORKBUN_DOMAIN"
  else
    name_short="$name"
    name_fqdn="$name.$PORKBUN_DOMAIN"
    out_name="$name"
  fi

  record_id="$(printf '%s' "$records_json" | jq -r --arg n1 "$name_short" --arg n2 "$name_fqdn" --arg t "$PORKBUN_RECORD_TYPE" '.records[] | select((.name == $n1 or .name == $n2) and .type == $t) | .id' | head -n1)"
  old_ip="$(printf '%s' "$records_json" | jq -r --arg n1 "$name_short" --arg n2 "$name_fqdn" --arg t "$PORKBUN_RECORD_TYPE" '.records[] | select((.name == $n1 or .name == $n2) and .type == $t) | .content' | head -n1)"

  if [ "$old_ip" = "$current_ip" ] && [ -n "$old_ip" ]; then
    echo "nochg $out_name $current_ip"
    had_nochg=1
    continue
  fi

  if [ -n "$record_id" ] && [ "$record_id" != "null" ]; then
    edit_payload="{\"apikey\":\"$PORKBUN_API_KEY\",\"secretapikey\":\"$PORKBUN_SECRET_API_KEY\",\"name\":\"$name_short\",\"type\":\"$PORKBUN_RECORD_TYPE\",\"content\":\"$current_ip\",\"ttl\":$PORKBUN_TTL}"
    edit_json="$(curl -fsS -H 'Content-Type: application/json' -d "$edit_payload" "$base/dns/edit/$PORKBUN_DOMAIN/$record_id")"
    edit_status="$(printf '%s' "$edit_json" | jq -r '.status // empty')"
    if [ "$edit_status" != "SUCCESS" ]; then
      echo "update failed for $out_name: $edit_status" >&2
      exit 1
    fi
    echo "good $out_name ${old_ip:-empty} -> $current_ip"
    had_change=1
    continue
  fi

  create_payload="{\"apikey\":\"$PORKBUN_API_KEY\",\"secretapikey\":\"$PORKBUN_SECRET_API_KEY\",\"name\":\"$name_short\",\"type\":\"$PORKBUN_RECORD_TYPE\",\"content\":\"$current_ip\",\"ttl\":$PORKBUN_TTL}"
  create_json="$(curl -fsS -H 'Content-Type: application/json' -d "$create_payload" "$base/dns/create/$PORKBUN_DOMAIN")"
  create_status="$(printf '%s' "$create_json" | jq -r '.status // empty')"
  if [ "$create_status" != "SUCCESS" ]; then
    echo "create failed for $out_name: $create_status" >&2
    exit 1
  fi
  echo "created $out_name -> $current_ip"
  had_change=1
done

if [ "$had_change" -eq 0 ] && [ "$had_nochg" -eq 1 ]; then
  exit 0
fi