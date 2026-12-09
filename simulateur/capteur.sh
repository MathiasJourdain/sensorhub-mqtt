#!/usr/bin/env bash
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "Usage: $0 <id-capteur> [lieu]"
  exit 1
fi

id="$1"
location="${2:-salon}"

mq_pub() {
  docker exec -i mosquitto mosquitto_pub "$@"
}

# 1. Annoncer la présence du capteur (retenu, QoS 1)
mq_pub -t "sensorhub/$id/status" -m "online" -q 1 -r

# 2. Maintenir une seule connexion ouverte avec testament (LWT)
#    et publier une mesure JSON toutes les 5 secondes
while true; do
  ts=$(date -u +%FT%TZ)
  temp="$((18 + RANDOM % 10)).$((RANDOM % 10))"
  humidity=$((40 + RANDOM % 30))
  echo "{\"v\": 1, \"ts\": \"$ts\", \"location\": \"$location\", \"temperature\": $temp, \"humidity\": $humidity}"
  sleep 5
done | mq_pub -i "$id" \
  -t "sensorhub/$id/telemetry" \
  -q 0 -l \
  --will-topic "sensorhub/$id/status" \
  --will-payload "offline" \
  --will-qos 1 \
  --will-retain
