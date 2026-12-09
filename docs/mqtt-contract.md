# Contrat MQTT — SensorHub

## 1. Gabarit des topics

Tous les échanges suivent un gabarit unique en minuscules, sans espace, sans accent et sans `/` initial :

    sensorhub/{id-objet}/{type-de-message}

- **`sensorhub`** : préfixe fixe de l'application.
- **`{id-objet}`** : identifiant technique stable du capteur (ex. `thermo-01`). Il n'est pas répété dans le payload. Le lieu physique (`salon`, `bureau`...) peut changer et est donc placé dans le payload.
- **`{type-de-message}`** : famille de message (`telemetry`, `status`, `cmd`, `ack`), avec un seul sens autorisé par topic.

**Découverte des capteurs au démarrage :** l'application s'abonne à `sensorhub/+/status`. Comme chaque capteur publie son statut en message retenu (`-r`), l'application reçoit immédiatement la liste et l'état (`online` / `offline`) de tous les capteurs connus sans attendre une nouvelle mesure.

---

## 2. Tableau du contrat

| Topic | Sens | QoS | Retenu | Exemple de payload |
| :--- | :--- | :---: | :---: | :--- |
| `sensorhub/{id}/telemetry` | `objet → app` | `0` | Non | `{"v": 1, "ts": "2026-12-09T14:00:00Z", "location": "salon", "temperature": 21.5, "humidity": 48}` |
| `sensorhub/{id}/status` | `objet → app` | `1` | Oui | `online` (ou `offline` via testament) |
| `sensorhub/{id}/cmd` | `app → objet` | `1` | Non | `{"v": 1, "ts": "2026-12-09T14:05:00Z", "action": "set_interval", "interval_sec": 10}` |
| `sensorhub/{id}/ack` | `objet → app` | `1` | Non | `{"v": 1, "ts": "2026-12-09T14:05:01Z", "action": "set_interval", "status": "applied", "interval_sec": 10}` |

**Conventions des payloads :**
- **`v`** : version entière du schéma de message (`1`), pour faire évoluer le format sans casser les applications existantes.
- **`ts`** : horodatage de la mesure/action généré par l'émetteur au format ISO 8601 UTC (`YYYY-MM-DDTHH:MM:SSZ`).
- **Unités** : `temperature` en degrés Celsius (`°C`, nombre décimal avec point), `humidity` en pourcentage (`%`, entier), `interval_sec` en secondes.
- **Un seul abonnement pour toutes les mesures :** `sensorhub/+/telemetry`.

---

## 3. Justifications des choix (QoS et rétention)

- **`sensorhub/{id}/telemetry` (QoS 0, non retenu)** : les mesures arrivent fréquemment (toutes les 5 s), la perte ponctuelle d'une trame est sans impact et retenir une mesure risquerait d'afficher une valeur périmée à un abonné tardif.
- **`sensorhub/{id}/status` (QoS 1, retenu)** : la disponibilité d'un capteur est un état critique qui doit être livré de façon fiable et connu immédiatement par toute application qui se connecte après coup (couplé au testament LWT `offline`).
- **`sensorhub/{id}/cmd` (QoS 1, non retenu)** : une commande ne doit pas se perdre sur une micro-coupure, reste idempotente en cas de doublon (`set_interval` à une valeur fixe, pas un incrément) et ne doit pas être rejouée indéfiniment aux futurs abonnés.
- **`sensorhub/{id}/ack` (QoS 1, non retenu)** : l'accusé applicatif confirme à l'application que la commande a bien été exécutée ; QoS 1 garantit sa livraison sans le surcoût de QoS 2, et il s'agit d'un événement ponctuel non retenu.

*(Note : aucune famille n'utilise QoS 2, car son double accusé est plus lent et réservé aux cas critiques de facturation ou de comptage exact.)*

---

## 4. Commandes de vérification (statut retenu et testament)

    # Déclarer l'alias dans chaque terminal (sans -t sous Git Bash Windows)
    alias mq='DOCKER_CLI_HINTS=false docker exec -i mosquitto'

    # Terminal 1 : l'application observe les statuts de tous les capteurs
    mq mosquitto_sub -t 'sensorhub/+/status' -v

    # Terminal 2 : le capteur s'annonce online (retenu, QoS 1) puis maintient la connexion avec un testament
    mq mosquitto_pub -t sensorhub/thermo-01/status -m online -q 1 -r
    mq mosquitto_pub -i thermo-01 -t sensorhub/thermo-01/telemetry -l \
      --will-topic sensorhub/thermo-01/status \
      --will-payload offline --will-qos 1 --will-retain

    # Terminal 3 : simuler une coupure brutale du capteur
    mq pkill -9 mosquitto_pub
    # -> Terminal 1 affiche "sensorhub/thermo-01/status online" puis "sensorhub/thermo-01/status offline"

    # Vérifier la rétention : relancer un nouvel abonné tardif
    mq mosquitto_sub -t 'sensorhub/+/status' -v
    # -> Il reçoit immédiatement "sensorhub/thermo-01/status offline"

    # Nettoyer le message retenu après le test
    mq mosquitto_pub -t sensorhub/thermo-01/status -n -r
