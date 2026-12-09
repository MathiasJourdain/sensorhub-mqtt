# SensorHub MQTT — Séance 07

Dépôt de travail de la séance 07 : conception du contrat MQTT de SensorHub et simulation d'une mini-flotte de capteurs avec supervision.

## Contenu du dépôt

- `docs/mqtt-contract.md` : contrat MQTT complet de SensorHub (topics, sens, QoS, rétention, payloads, vérifications).
- `simulateur/capteur.sh` : simulation d'un capteur (statut retenu, connexion persistante avec testament LWT, télémétrie JSON toutes les 5 s).
- `simulateur/superviseur.sh` : superviseur qui filtre les mesures, lève une alerte au-delà d'un seuil et ignore les messages invalides.
- `captures/` : preuves d'exécution des manipulations (Preuves 1 à 4).

## Paliers réalisés

- [x] Étapes 0 à 3 : manipulations et questions de lecture
- [x] Étape 4 : contrat MQTT (`docs/mqtt-contract.md`)
- [x] Étape 5 — Palier A : 3 capteurs en parallèle (`simulateur/capteur.sh`)
- [x] Étape 5 — Palier B : détection de panne via testament (`pkill -9` vs `Ctrl+C`)
- [x] Étape 5 — Palier C : superviseur d'alerte et tolérance aux messages invalides (`simulateur/superviseur.sh`)

---

## Lancement du simulateur

Prérequis : le conteneur `mosquitto` de la séance 06 doit être démarré (`docker compose up -d`).

    # Rendre les scripts exécutables
    chmod +x simulateur/capteur.sh simulateur/superviseur.sh

    # Lancer 3 capteurs (dans 3 terminaux ou en arrière-plan)
    ./simulateur/capteur.sh thermo-01 salon &
    ./simulateur/capteur.sh thermo-02 cuisine &
    ./simulateur/capteur.sh thermo-03 bureau &

    # Observer les statuts (dans un autre terminal)
    docker exec -i mosquitto mosquitto_sub -t 'sensorhub/+/status' -v

    # Lancer le superviseur avec un seuil à 24 °C
    ./simulateur/superviseur.sh 24

---

## Réponses aux questions de lecture

### Étape 1 — Arborescence des topics (07.A)

1. **Lieu dans le payload plutôt que dans le topic :** Le lieu physique d'un capteur peut changer si l'objet est déplacé, ce qui casserait son topic et les abonnements associés. Le placer dans le payload permet de garder un topic et un identifiant d'objet stables.
2. **Ce que reçoit le terminal 1 (`serre/+/telemetry`) :** Il reçoit uniquement les deux messages `telemetry` de `device-01` et `device-02`. Il ne reçoit pas le message `status` car le filtre impose exactement `telemetry` comme troisième niveau.
3. **Pourquoi un objet ne publie jamais sur `cmd` :** Chaque topic a un seul sens de circulation (`app → objet` pour `cmd`), afin que chaque acteur sache exactement où écouter et qu'un objet ne reçoive jamais ses propres messages.
4. **Différence entre `+` et `#` :** `+` remplace exactement un seul niveau de topic (ex. `sensorhub/+/telemetry` pour les mesures de tous les capteurs), alors que `#` remplace zéro, un ou plusieurs niveaux en fin de filtre (ex. `sensorhub/thermo-01/#` pour tous les messages d'un capteur donné).

### Étape 2 — Contrat de messages (07.B)

5. **Pourquoi `{"t": "21,5"}` viole le contrat et qui le détecte :** Le nom du champ est ambigu (`t` au lieu de `temperature`), il manque la version `v` et la date `ts`, et la virgule transforme le nombre en texte. Comme le broker relaie le payload sans le valider, c'est à l'application réceptrice (ou au superviseur) de détecter et rejeter le message.
6. **Pourquoi `ts` est écrit par l'objet :** La date de réception n'est pas celle de la mesure à cause des latences ou coupures réseau. Par exemple, un capteur déconnecté 20 minutes qui stocke 4 mesures en mémoire puis les envoie d'un coup au retour du réseau leur donnerait toutes la même heure si c'était l'application qui datait à la réception.
7. **Rôle du champ `v` :** Il indique la version du format du payload pour permettre de faire évoluer le schéma des messages dans le temps sans casser les applications déjà déployées.
8. **JSON ou binaire pour du LoRaWAN facturé à l'octet :** Un format binaire (comme Protobuf), car il divise fortement la taille du message (environ 15 octets contre ~70 octets en JSON), ce qui réduit le coût réseau et la consommation d'énergie.

### Étape 3 — Fiabiliser la livraison (07.C)

9. **Doublons en QoS 1 et commande tolérante :** En QoS 1 (« au moins une fois »), si l'accusé `PUBACK` est perdu, l'émetteur renvoie le message et le destinataire peut le recevoir deux fois. « Régler à 20 °C » est tolérant (idempotent), contrairement à « monter de 1 °C » qui décalerait la consigne en cas de doublon.
10. **Statut retenu vs flux de mesures non retenu :** Le statut représente un état durable qu'un abonné arrivant plus tard doit connaître dès l'ouverture. À l'inverse, un flux de mesures est une suite d'événements fréquents et éphémères : retenir une mesure risquerait de fournir une donnée obsolète.
11. **Testament lors d'une déconnexion propre :** Non, le testament (LWT) ne se déclenche qu'en cas de coupure brutale sans paquet `DISCONNECT`. Lors d'une déconnexion propre, l'objet doit publier lui-même `offline` avant de fermer sa connexion.
12. **Cas où une température peut rester en QoS 0 :** Lorsque les mesures sont envoyées fréquemment (ex. toutes les 5 à 10 secondes) pour du suivi continu : si une mesure se perd sur une micro-coupure, la suivante arrive aussitôt sans conséquence.

---

## Explications du mini-projet (Étape 5)

- **Palier A — Pourquoi garder la connexion ouverte :** Une boucle qui relancerait `mosquitto_pub` à chaque mesure ouvrirait puis fermerait proprement la connexion toutes les 5 secondes, ce qui rendrait le testament (LWT) inutile puisque le broker ne le déclenche jamais après une fermeture propre.
- **Palier B — Arrêt par `Ctrl+C` au premier plan :** `offline` n'apparaît pas (contrairement au `pkill -9`), car `Ctrl+C` interrompt la boucle `while` et ferme l'entrée standard (`stdin`) du pipe, ce qui fait quitter `mosquitto_pub -l` proprement en envoyant un paquet `DISCONNECT` au broker (sans déclencher le testament).
- **Palier C — Pourquoi « le réseau est une entrée non fiable » :** Comme le broker MQTT accepte et relaie n'importe quel payload sans vérifier son schéma, un capteur buggué, une ancienne version ou un tiers peut publier des données malformées ou de mauvais type. Tout programme abonné doit donc systématiquement valider les messages reçus et rejeter les entrées invalides sans planter.

## Piège rencontré

- Sous Git Bash (MinTTY) sur Windows, `docker exec -it` échoue avec `the input device is not a TTY` et ajoute des retours chariot `\r` dans les flux redirigés. Il faut donc utiliser `docker exec -i` (sans `-t`) dans l'alias et dans les scripts du simulateur.

---

## Preuves d'exécution

### Preuve 1 — Message retenu reçu par un abonné tardif (Étape 3.1)
![Preuve 1 - Message retenu](captures/preuve-1.png)

### Preuve 2 — Testament déclenché après `pkill -9` (Étape 3.2)
![Preuve 2 - Testament LWT](captures/preuve-2.png)

### Preuve 3 — Abonné recevant les mesures des 3 capteurs (Palier A)
![Preuve 3 - Flotte de 3 capteurs](captures/preuve-3.png)

### Preuve 4 — Superviseur de statuts : `online`, coupure `pkill -9` → `offline`, relance → `online`, puis `Ctrl+C` (Palier B)
![Preuve 4 - Détection de panne](captures/preuve-4.png)
