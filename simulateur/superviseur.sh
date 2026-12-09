#!/usr/bin/env bash
set -u

seuil="${1:-24}"
echo "Superviseur démarré (seuil d'alerte : ${seuil} °C)..."

# Sans -t sur docker exec pour éviter les retours chariot \r qui cassent jq et grep
docker exec -i mosquitto mosquitto_sub -t 'sensorhub/+/telemetry' -F '%t %p' | while IFS= read -r line; do
  line="${line%$'\r'}"
  topic="${line%% *}"
  payload="${line#* }"

  # Lecture et validation du JSON (jq si disponible, sinon fallback grep/sed)
  if command -v jq >/dev/null 2>&1; then
    temp=$(printf '%s\n' "$payload" | jq -er 'if (.temperature | type) == "number" then .temperature else empty end' 2>/dev/null) || {
      echo "[INVALIDE] $topic -> message ignoré : $payload"
      continue
    }
  else
    # Fallback sans jq : extrait uniquement une valeur numérique après "temperature":
    temp=$(printf '%s\n' "$payload" | grep -oE '"temperature"[[:space:]]*:[[:space:]]*-?[0-9]+(\.[0-9]+)?' | head -n 1 | sed -E 's/.*:[[:space:]]*//')
    if [ -z "$temp" ]; then
      echo "[INVALIDE] $topic -> message ignoré : $payload"
      continue
    fi
  fi

  # Comparaison de nombres décimaux avec awk (LC_ALL=C force le point décimal)
  is_alert=$(LC_ALL=C awk -v t="$temp" -v s="$seuil" 'BEGIN { print (t > s) ? 1 : 0 }')
  if [ "$is_alert" -eq 1 ]; then
    echo "[ALERTE] $topic : ${temp} °C > ${seuil} °C | $payload"
  else
    echo "[OK]     $topic : ${temp} °C"
  fi
done
