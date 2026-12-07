# Infrastructure as Code — Plateforme Linux, IAM, Observabilité & SSO

![Ansible](https://img.shields.io/badge/Ansible-IaC-EE0000?logo=ansible&logoColor=white)
![Podman](https://img.shields.io/badge/Podman-Rootless-892CA0?logo=podman&logoColor=white)
![Traefik](https://img.shields.io/badge/Traefik-v3.1-24A1C1?logo=traefikproxy&logoColor=white)
![FreeIPA](https://img.shields.io/badge/FreeIPA-LDAP%20%2F%20Kerberos-CC0000?logo=redhat&logoColor=white)
![Keycloak](https://img.shields.io/badge/Keycloak-OIDC%20%2F%20SSO-4D4D4D?logo=keycloak&logoColor=white)
![Prometheus](https://img.shields.io/badge/Prometheus-v3.15.1-E6522C?logo=prometheus&logoColor=white)
![Grafana](https://img.shields.io/badge/Grafana-13.2.4%20%2B%20Tempo-F46800?logo=grafana&logoColor=white)
![Netbox](https://img.shields.io/badge/Netbox-v4.1%20IPAM-1B75BC)

Plateforme d'infrastructure Linux complète déployée en **Infrastructure as Code (Ansible)** de manière reproductible, sécurisée, testée et strictement idempotente (`changed=0` au second passage).

Ce projet — initialement conçu dans le cadre d'un **Master 2 en Administration des Systèmes** — met en œuvre une architecture proche d'un environnement de production sur conteneurs **Podman rootless**, couvrant l'ensemble du cycle de vie d'un SI : **réseau & IPAM/DNS**, **gestion centralisée des identités (IAM)**, **sauvegardes chiffrées supervisées**, **observabilité (métriques, alerting, traces distribuées)** et **authentification SSO moderne (OIDC + ForwardAuth)**.

---

## Points clés & compétences démontrées

- **Infrastructure as Code & Automatisation** : 15 rôles Ansible modulaires et 27 playbooks idempotents, versions d'images figées (aucun tag `latest`), gestion des secrets exclusivement chiffrée en AES-256 via **Ansible Vault**.
- **Conteneurisation sécurisée (Defense in Depth)** : exécution **Podman rootless**, systèmes de fichiers en lecture seule (`read_only: true`), images sans privilèges (`nginx-unprivileged` UID 101) versionnées par empreinte `sha-<12hex>`, modèle `forwardAuth` *fail-closed*.
- **Source de vérité unique (CMDB → DNS → Supervision)** : inventaire **Netbox** synchronisé automatiquement vers **BIND9** (`A` + `SRV`), alimentant la découverte dynamique des cibles **Prometheus** sans modification manuelle.
- **IAM, Contrôle d'accès & SSO** : annuaire **FreeIPA** (LDAP, Kerberos, CA), règles **HBAC + sudo** sur Linux via SSSD, fédération LDAP en lecture seule dans **Keycloak 26** et protection applicative **OIDC (Authorization Code + PKCE `S256`)** via `oauth2-proxy` + **Traefik**.
- **Observabilité & Résilience** : collecte métriques, règles d'alerte validées unitairement (`promtool` / `amtool`), tableaux de bord **Grafana** provisionnés par code, traces distribuées **OpenTelemetry / Tempo** et sauvegardes **Restic** chiffrées à supervision automatisée.
- **Validation automatisée** : tests unitaires de règles d'alertes, matrice de contrôle SSH/`sudo` (`tests/test_acces.sh`) et tests de bout en bout du flux SSO et anti-usurpation d'en-têtes (`tests/sso.sh`).

---

## Architecture globale

```mermaid
flowchart TB
    User["Client / Navigateur — Tunnel SSH SOCKS5h"]

    subgraph Edge["Routage & Sécurité d'entrée"]
        Traefik["Traefik v3.1 — Reverse Proxy, OTLP & Metrics"]
        OAuth2["oauth2-proxy v7.15.5 — ForwardAuth / RBAC"]
        Site["Portail interne — nginx-unprivileged RO + SSI"]
    end

    subgraph IAM["Identités & Authentification (IAM / SSO)"]
        Keycloak["Keycloak 26.8.1 (Prod) — OIDC / PKCE S256 + PostgreSQL"]
        FreeIPA["FreeIPA (Podman RO) — LDAP / Kerberos / CA Dogtag"]
        SSSD["Hôte Linux — SSSD / PAM / SSH / HBAC / sudo"]
    end

    subgraph Core["Source de vérité, DNS & Sauvegardes"]
        Netbox["Netbox v4.1 (DCIM / IPAM) — PostgreSQL 15 + Redis 7"]
        BIND9["BIND9 natif (:53) — Zone tp.lan (A + SRV + TXT)"]
        Restic["Restic (Cron 02h30) — Chiffrement AES-256"]
    end

    subgraph Obs["Observabilité (Métriques, Alertes & Traces)"]
        NodeExp["node_exporter natif (:9100) — systemd + textfile"]
        Prom["Prometheus v3.15.1 — DNS SD SRV + TSDB bornée"]
        AM["Alertmanager v0.34.1 — Groupement & Inhibition"]
        Mailpit["Mailpit v1.31.6 — SMTP + Web UI"]
        Tempo["Grafana Tempo 3.1.1 — Traces OTLP gRPC/HTTP"]
        HotROD["HotROD 2.22.0 — Microservices OpenTelemetry"]
        Grafana["Grafana 13.2.4 — Dashboards & Explore"]
    end

    User --> Traefik
    User -.->|"HTTPS :443"| FreeIPA

    Traefik --> OAuth2
    OAuth2 --> Site
    OAuth2 <-->|"OIDC / JWT"| Keycloak
    Keycloak -->|"LDAP Bind (RO)"| FreeIPA
    SSSD <-->|"LDAP / Kerberos"| FreeIPA

    Netbox -->|"Sync IaC (A + SRV)"| BIND9
    FreeIPA -.->|"SRV / TXT ($INCLUDE)"| BIND9

    Restic -->|"pg_dump"| Netbox
    Restic -->|"ipa-backup --online"| FreeIPA
    Restic -->|"Métrique .prom atomique"| NodeExp

    Prom -->|"DNS SD (_node-exporter._tcp)"| BIND9
    Prom -->|"Scrape /metrics"| NodeExp
    Prom -->|"Scrape /metrics"| Traefik
    Prom --> AM --> Mailpit

    Traefik -->|"OTLP HTTP"| Tempo
    Traefik --> HotROD -->|"OTLP HTTP"| Tempo
    Grafana --> Prom
    Grafana --> Tempo
```

---

## Les 4 piliers de l'infrastructure

Le dépôt est structuré en 4 modules incrémentaux (`playbooks/tp1` à `playbooks/tp4`), chacun autonome et orchestré par son playbook maître `site.yml`.

### 1. Socle réseau, reverse proxy & CMDB (`playbooks/tp1`)
- **Podman rootless** : configuration non privilégiée avec persistance des services utilisateurs (`loginctl enable-linger`, `podman-restart.service`) et réseau dédié `infra_net`.
- **Traefik v3.1** : découverte dynamique via le socket API Podman, routage par nom de domaine (`*.tp.lan`), exposition des métriques Prometheus (`:8081`) et export de traces OTLP.
- **Netbox v4.1 (DCIM / IPAM)** : déploiement de la pile complète (Netbox, PostgreSQL 15, Redis 7) avec initialisation idempotente du site, du cluster et des machines.
- **BIND9 & synchronisation DNS automatique** : serveur DNS autoritaire natif sur `tp.lan` alimenté directement depuis l'API Netbox (enregistrements `A` et `SRV`).

### 2. Identités centralisées, contrôle d'accès & sauvegardes (`playbooks/tp2`)
- **FreeIPA conteneurisé (`--read-only`)** : déploiement LDAP (389-ds), KDC Kerberos (`TP.LAN`), autorité de certification Dogtag et publication des enregistrements `SRV`/`TXT` via un fichier `$INCLUDE` dédié dans BIND9.
- **Identités & accès comme du code** : gestion déclarative des groupes (`admins-infra`, `devs`, `stagiaires`), utilisateurs avec clés SSH Ed25519, enrôlement **SSSD/NSS/PAM/SSH** et politique **HBAC + sudo** (principe du moindre privilège).
- **Sauvegardes chiffrées supervisées (Restic)** : exécution quotidienne (cron `02h30`) combinant `pg_dump` (Netbox) et `ipa-backup --data --online` (FreeIPA), politique de rétention (`7d / 4w / 6m`) et écriture atomique d'une métrique Prometheus (`sauvegarde_derniere_reussite_timestamp_seconds`).

### 3. Supervision, alerting & traces distribuées (`playbooks/tp3`)
- **Métriques hôte & services** : `node_exporter` natif (collecteurs `textfile` et `systemd` ciblé sur `named`, `ssh`, `sssd`, `cron`) + **Prometheus v3.15.1** avec rétention bornée (`15d` / `512MB`) et rechargement à chaud (`POST /-/reload`).
- **Découverte dynamique par DNS SRV** : tout service `node-exporter` déclaré dans Netbox génère automatiquement un enregistrement `_node-exporter._tcp.tp.lan. IN SRV` dans BIND9, découvert nativement par Prometheus (`dns_sd_configs`).
- **Alerting testé en amont** : 6 règles d'alerte (`CibleInjoignable`, `DisquePresquePlein`, `DisquePleinSous24h` via `predict_linear`, `MemoireFaible`, `SauvegardeEnRetard`, `AucuneCibleNode`) validées par `promtool test rules` avant tout déploiement, routées vers **Alertmanager v0.34.1** (validé par `amtool`, règle d'inhibition) et **Mailpit v1.31.6**.
- **Visualisation & Tracing OpenTelemetry** : **Grafana 13.2.4** entièrement provisionné par fichiers (sources Prometheus & Tempo, dashboard *Node Exporter Full* ID 1860 + dashboard personnalisé *Infrastructure*), **Grafana Tempo 3.1.1** et application microservices **HotROD** instrumentée OTLP.

### 4. Authentification moderne OIDC / SSO & ForwardAuth (`playbooks/tp4`)
- **Application interne durcie (`site/`)** : image construite à partir de `nginx-unprivileged:1.31.7-alpine` (UID 101, port 8080), exécutée en **lecture seule**, étiquetée par hash SHA-256 des sources (`sha-<12hex>`), affichant l'identité via **SSI** sans code d'authentification embarqué.
- **Keycloak 26.8.1 en mode production** : adossé à PostgreSQL 15 dédié, JVM bornée (`-Xms256m -Xmx512m`), entièrement configuré comme du code (`community.general`).
- **Fédération LDAP FreeIPA en lecture seule** : compte de service dédié (`uid=keycloak,cn=sysaccounts,...`), royaume `tp` avec protection anti-brute-force, mappers d'attributs (`givenName`) et exposition des groupes dans la portée OIDC `groups`.
- **Contrôle d'accès OIDC via `oauth2-proxy` + Traefik `forwardAuth`** : client confidentiel `portail` avec flux **Authorization Code + PKCE (`S256`)**, filtrage RBAC par groupes (`admins-infra` et `devs` autorisés ; `stagiaires` → `403`), écrasement systématique des en-têtes `X-Auth-Request-*` par Traefik et déconnexion complète (destruction du cookie `_portail` + *RP-Initiated Logout* Keycloak).

```mermaid
sequenceDiagram
    autonumber
    actor User as Navigateur
    participant Traefik as Traefik (:8080)
    participant Proxy as oauth2-proxy (:4180)
    participant KC as Keycloak (OIDC)
    participant IPA as FreeIPA (LDAP)
    participant Site as Site nginx (RO)

    User->>Traefik: GET http://site.tp.lan:8080/
    Traefik->>Proxy: ForwardAuth (sans session)
    Proxy-->>User: 302 Redirect -> Keycloak /auth (PKCE S256)
    User->>KC: Authentification (login / mot de passe)
    KC->>IPA: LDAP Bind + lecture des groupes
    IPA-->>KC: Identité validée + groupes
    KC-->>User: 302 /oauth2/callback?code=...
    User->>Traefik: GET /oauth2/callback
    Traefik->>Proxy: Route /oauth2/*
    Proxy->>KC: POST /token (code + client_secret + code_verifier)
    KC-->>Proxy: id_token + access_token (claims aud, groups)
    Note over Proxy: Vérification RBAC groupes (stagiaires -> 403)
    Proxy-->>User: 302 / + Cookie _portail (AES-256)
    User->>Traefik: GET / (Cookie _portail)
    Traefik->>Proxy: ForwardAuth
    Proxy-->>Traefik: 202 + X-Auth-Request-*
    Note over Traefik: Écrase tout en-tête forgé (authResponseHeaders)
    Traefik->>Site: GET / + en-têtes authentifiés
    Site-->>User: 200 OK (HTML SSI personnalisé)
```

---

## Stack technique

| Catégorie | Technologies & versions figées |
| --- | --- |
| **IaC & Orchestration** | Ansible (`containers.podman`, `ansible.posix`, `freeipa.ansible_freeipa`, `community.crypto`, `community.general 10.7.9`), Ansible Vault (AES-256) |
| **Conteneurisation** | Podman (rootless, réseau `infra_net`, volumes nommés, conteneurs `read_only`) |
| **Réseau & IPAM** | Traefik `v3.1`, BIND9 (natif), Netbox `v4.1`, PostgreSQL `15-alpine`, Redis `7-alpine` |
| **IAM & SSO** | FreeIPA (`almalinux-9`), SSSD/PAM/SSH, Keycloak `26.8.1`, `oauth2-proxy v7.15.5`, `nginx-unprivileged 1.31.7-alpine` |
| **Observabilité** | `node_exporter` (natif), Prometheus `v3.15.1`, Alertmanager `v0.34.1`, Mailpit `v1.31.6`, Grafana `13.2.4`, Grafana Tempo `3.1.1`, HotROD `2.22.0` |
| **Sauvegarde** | Restic (chiffrement AES-256, déduplication, politique `forget --prune`), cron |

---

## Choix d'ingénierie & bonnes pratiques

- **Source de vérité unique** : le rôle `netbox_dns_sync` génère l'intégralité de la zone BIND9 (`A` + `SRV`) depuis Netbox, évitant toute dérive de configuration entre inventaire, DNS et découverte Prometheus.
- **Validation pré-déploiement & rechargement sans coupure** : les configurations Prometheus et Alertmanager sont vérifiées par `promtool check config`, `promtool check rules`, `promtool test rules` et `amtool check-config` avant déploiement ; les répertoires (et non des fichiers isolés) sont montés en bind-mount pour préserver la visibilité lors des remplacements atomiques d'inodes, puis rechargés à chaud via `POST /-/reload`.
- **Élimination des angles morts de supervision** : la règle `AucuneCibleNode` (`absent(up{job="node"})`) détecte une panne totale de découverte DNS SRV qu'une simple alerte `up == 0` ne verrait pas ; le script de sauvegarde écrit sa métrique Prometheus en dernière étape via un fichier temporaire + `mv -f` (opération POSIX atomique).
- **Frontière de confiance & sécurité applicative** : les en-têtes `X-Auth-Request-*` sont systématiquement écrasés par Traefik (`authResponseHeaders`), le middleware `forwardAuth` fonctionne en mode *fail-closed* (erreur `500` si `oauth2-proxy` est arrêté) et la déconnexion enchaîne révocation du cookie proxy et logout OIDC Keycloak.

### Pistes d'industrialisation (production)

Le projet s'exécute sur une VM Linux unique accessible via tunnel SSH SOCKS5. Pour un déploiement multi-nœuds en production, les évolutions identifiées sont :
1. **Chiffrement interne de bout en bout** : TLS/ACME interne sur Traefik, liaison **LDAPS (`:636`)** avec truststore CA FreeIPA dans Keycloak, et restriction pare-feu/mTLS sur `node_exporter:9100`.
2. **Isolation réseau stricte** : séparation du réseau backend Traefik ↔ applications (empêchant tout contournement du `forwardAuth`) et exposition de `/admin/` Keycloak sur un FQDN/bastion dédié.
3. **Collecte OpenTelemetry découplée** : ajout d'un **OpenTelemetry Collector** devant Tempo (échantillonnage *tail-based*, filtrage PII, mise en tampon).

---

## Tests automatisés & validation

| Contrôle | Méthode / Script | Périmètre vérifié |
| --- | --- | --- |
| **Idempotence IaC** | Rejeu des playbooks maîtres `playbooks/tp*/site.yml` | `changed=0` et `failed=0` au second passage |
| **Alertes Prometheus** | `promtool test rules` ([alertes-test.yml](configs/prometheus/tests/alertes-test.yml)) | Validation unitaire de chaque règle d'alerte |
| **Configuration Alertmanager** | `amtool check-config` | Syntaxe, routes, récepteurs et règles d'inhibition |
| **Contrôle d'accès Linux** | [`./tests/test_acces.sh`](tests/test_acces.sh) | Matrice SSH par clé LDAP + élévation `sudo` (`alice` SSH+sudo, `bob` SSH seul, `charlie` refusé) |
| **Flux SSO OIDC & sécurité** | [`./tests/sso.sh`](tests/sso.sh) | Redirection sans session, RBAC par groupe (`200` vs `403`), neutralisation d'en-tête forgé et déconnexion complète |

Exemple de sortie de la suite E2E SSO (`SSO_PASSWORD='***' ./tests/sso.sh`) :

```text
== sans session
accès au site 302 -> http://keycloak.tp.lan:8080/realms/tp/protocol/openid-connect/auth?…
== alice
accès au site AUTORISÉ (alice, groupes admins-infra,ipausers, email alice@tp.lan)
== bob
accès au site AUTORISÉ (bob, groupes devs,ipausers, email bob@tp.lan)
== charlie
accès au site refusé (403)
== en-tête forgé (session de bob + X-Auth-Request-Preferred-Username: alice)
en-tête forgé neutralisé : la page affiche toujours bob (groupes devs,ipausers)
== déconnexion (alice)
déconnexion complète vérifiée : 302 -> retour au formulaire Keycloak (pas de reconnexion automatique)
--------------------------------------------------------------------------------
RÉSULTAT : SUCCÈS — Tous les scénarios SSO (OIDC + forwardAuth) sont conformes.
```

---

## Structure du dépôt

```text
.
├── ansible.cfg                       # Configuration Ansible (inventaire, rôles, collections)
├── requirements.yml                  # Dépendances Ansible Galaxy (versions figées)
├── inventories/
│   └── hosts.ini                     # Inventaire local + pilotage du conteneur FreeIPA (podman)
├── group_vars/
│   ├── all/
│   │   ├── vars.yml                  # Variables globales non sensibles (socle, IAM, observabilité)
│   │   └── tp4.yml                   # Variables globales non sensibles (SSO / OIDC / portail)
│   └── vault.yml.example             # Modèle de secrets (copier vers vault.yml et chiffrer via Vault)
├── configs/                          # Configurations versionnées hors Jinja2
│   ├── prometheus/regles/alertes.yml # Règles d'alerte Prometheus
│   ├── prometheus/tests/             # Tests unitaires promtool
│   ├── grafana/dashboards/           # Dashboard JSON provisionné par code
│   └── tempo/tempo.yml               # Configuration Grafana Tempo
├── site/                             # Sources du portail interne (Containerfile, nginx SSI)
├── playbooks/
│   ├── tp1/                          # Socle : Podman, Traefik, Netbox, BIND9, sync DNS
│   ├── tp2/                          # IAM & Backup : FreeIPA, identités, SSSD/HBAC/sudo, Restic
│   ├── tp3/                          # Observabilité : node_exporter, Prometheus, Alertmanager, Grafana, Tempo
│   └── tp4/                          # SSO : site RO, Keycloak, fédération LDAP, oauth2-proxy
├── roles/                            # 15 rôles Ansible modulaires et réutilisables
└── tests/
    ├── test_acces.sh                 # Validation automatisée SSH + sudo (FreeIPA)
    └── sso.sh                        # Validation E2E du flux OIDC + anti-spoofing
```

---

## Démarrage rapide

### Prérequis
- VM Linux (Ubuntu/Debian) avec Python 3, Ansible et accès `sudo`.
- Ressources recommandées : **≥ 5 Go d'espace disque libre** et **≥ 2 Go de RAM disponible** (pour héberger l'ensemble de la pile conteneurisée).

### 1. Installer les collections Ansible

```bash
ansible-galaxy collection install -r requirements.yml
```

### 2. Configurer les secrets (Ansible Vault)

Aucun secret n'est versionné dans ce dépôt (`group_vars/vault.yml` est ignoré par Git). Initialisez votre coffre-fort chiffré en AES-256 à partir du modèle fourni :

```bash
cp group_vars/vault.yml.example group_vars/vault.yml
# Éditer group_vars/vault.yml pour renseigner vos propres secrets, puis chiffrer :
ansible-vault encrypt group_vars/vault.yml
```

### 3. Déployer la plateforme complète

```bash
# 1. Socle (Podman rootless, Traefik, Netbox, BIND9, sync DNS)
ansible-playbook playbooks/tp1/site.yml --ask-vault-pass

# 2. IAM & Sauvegardes (FreeIPA, identités, SSSD/HBAC/sudo, Restic)
ansible-playbook playbooks/tp2/site.yml --ask-vault-pass

# 3. Observabilité (node_exporter, Prometheus, Alertmanager, Grafana, Tempo, HotROD)
ansible-playbook playbooks/tp3/site.yml --ask-vault-pass

# 4. Application moderne & SSO (site RO, Keycloak, fédération LDAP, oauth2-proxy)
ansible-playbook playbooks/tp4/site.yml --ask-vault-pass
```

> Ajoutez `-K` (`--ask-become-pass`) si l'élévation `sudo` requiert un mot de passe.

### 4. Accéder aux interfaces (via tunnel SSH SOCKS5)

Une fois la pile déployée, tous les services internes sont joignables sur la zone `tp.lan` via un tunnel SSH SOCKS5h (`127.0.0.1:1080`) :

| Service | URL | Protection / Accès |
| --- | --- | --- |
| **Portail interne** | `http://site.tp.lan:8080/` | SSO OIDC Keycloak (`admins-infra` & `devs`) |
| **Keycloak (Admin)** | `http://keycloak.tp.lan:8080/admin/` | Compte administrateur (Vault) |
| **FreeIPA Web UI** | `https://ipa.tp.lan` | Compte `admin` FreeIPA (Vault) |
| **Netbox (IPAM/DCIM)** | `http://netbox.tp.lan:8080` | Superutilisateur Netbox (Vault) |
| **Grafana** | `http://grafana.tp.lan:8080` | Compte `admin` (Vault) |
| **Prometheus** | `http://prometheus.tp.lan:8080` | Interne (`tp.lan`) |
| **Alertmanager** | `http://alertmanager.tp.lan:8080` | Interne (`tp.lan`) |
| **Mailpit (Webmail)** | `http://mail.tp.lan:8080` | Interne (`tp.lan`) |
| **HotROD (Traces)** | `http://hotrod.tp.lan:8080` | Interne (`tp.lan`) |
| **Dashboard Traefik** | `http://traefik.tp.lan:8080/dashboard/` | Interne (`tp.lan`) |
