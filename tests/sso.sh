#!/usr/bin/env bash
# =============================================================================
# TP4 — Étape 4 : Test automatisé du flux SSO OIDC comme un navigateur
# =============================================================================
# Rejoue avec curl la navigation complète vers site.tp.lan :
#   1. Accès sans session (302 vers Keycloak)
#   2. Connexion d'alice (admins-infra -> 200 AUTORISÉ)
#   3. Connexion de bob (devs -> 200 AUTORISÉ)
#   4. Connexion de charlie (stagiaires -> 403 refusé)
#   5. En-tête forgé X-Auth-Request-Preferred-Username: alice avec la session de bob
#   6. Déconnexion complète d'alice (/oauth2/sign_out -> logout Keycloak -> 302 login)
#
# Usage :
#   SSO_PASSWORD='<mot_de_passe_freeipa>' ./tests/sso.sh
#   ou simplement :
#   ./tests/sso.sh   (demande le mot de passe interactivement, sans l'afficher)
#
# Variables optionnelles si chaque utilisateur a un mot de passe différent :
#   PASS_ALICE='...' PASS_BOB='...' PASS_CHARLIE='...' ./tests/sso.sh
#   SITE_URL='http://site.tp.lan:8080' KEYCLOAK_URL='http://keycloak.tp.lan:8080'
#
# Retourne 0 si tous les contrôles réussissent, 1 sinon.

set -uo pipefail

SITE_URL="${SITE_URL:-http://site.tp.lan:8080}"
KEYCLOAK_URL="${KEYCLOAK_URL:-http://keycloak.tp.lan:8080}"
REALM="${REALM:-tp}"
SSO_PASSWORD="${SSO_PASSWORD:-}"
PASS_ALICE="${PASS_ALICE:-$SSO_PASSWORD}"
PASS_BOB="${PASS_BOB:-$SSO_PASSWORD}"
PASS_CHARLIE="${PASS_CHARLIE:-$SSO_PASSWORD}"

if [ -z "${PASS_ALICE}" ] || [ -z "${PASS_BOB}" ] || [ -z "${PASS_CHARLIE}" ]; then
    if [ -t 0 ]; then
        read -rsp "Mot de passe FreeIPA des comptes (alice/bob/charlie) : " PROMPT_PASS
        echo ""
        PASS_ALICE="${PASS_ALICE:-$PROMPT_PASS}"
        PASS_BOB="${PASS_BOB:-$PROMPT_PASS}"
        PASS_CHARLIE="${PASS_CHARLIE:-$PROMPT_PASS}"
    else
        echo "Erreur : définissez SSO_PASSWORD (ou PASS_ALICE/PASS_BOB/PASS_CHARLIE) dans l'environnement." >&2
        exit 2
    fi
fi

TMPDIR_SSO="$(mktemp -d)"
trap 'rm -rf "${TMPDIR_SSO}"' EXIT

ERRORS=0

# --- Helpers Python (stdlib uniquement) pour parser HTML proprement ---

extract_login_action() {
    python3 - "$1" "$2" <<'PY'
import html, re, sys
from urllib.parse import urljoin

with open(sys.argv[1], encoding="utf-8", errors="ignore") as f:
    content = f.read()
base_url = sys.argv[2]

m = re.search(r'<form\b[^>]*\bid=["\']kc-form-login["\'][^>]*>', content, re.I | re.S)
if not m:
    sys.exit(1)
am = re.search(r'\baction=["\']([^"\']+)["\']', m.group(0), re.I)
if not am:
    sys.exit(1)
print(urljoin(base_url, html.unescape(am.group(1))))
PY
}

extract_ssi_field() {
    python3 - "$1" "$2" <<'PY'
import html, re, sys

with open(sys.argv[1], encoding="utf-8", errors="ignore") as f:
    content = f.read()
field_id = sys.argv[2]

m = re.search(
    r'id=["\']' + re.escape(field_id) + r'["\'][^>]*>(.*?)</',
    content,
    re.I | re.S,
)
if not m:
    print("")
    sys.exit(0)
text = re.sub(r'<[^>]+>', '', m.group(1))
print(html.unescape(text).strip())
PY
}

extract_logout_href() {
    python3 - "$1" "$2" <<'PY'
import html, re, sys
from urllib.parse import urljoin

with open(sys.argv[1], encoding="utf-8", errors="ignore") as f:
    content = f.read()
base_url = sys.argv[2]

m = re.search(r'<a\b[^>]*\bid=["\']logout-link["\'][^>]*>', content, re.I | re.S)
if not m:
    sys.exit(1)
hm = re.search(r'\bhref=["\']([^"\']+)["\']', m.group(0), re.I)
if not hm:
    sys.exit(1)
print(urljoin(base_url, html.unescape(hm.group(1))))
PY
}

# Détecte si Keycloak 26 affiche une page de confirmation de déconnexion (logout-confirm)
# et retourne "ACTION_URL|SESSION_CODE" si présent, vide sinon.
extract_logout_confirm() {
    python3 - "$1" "$2" <<'PY'
import html, re, sys
from urllib.parse import urljoin

with open(sys.argv[1], encoding="utf-8", errors="ignore") as f:
    content = f.read()
base_url = sys.argv[2]

m = re.search(r'<form\b[^>]*\baction=["\']([^"\']*logout-confirm[^"\']*)["\'][^>]*>(.*?)</form>', content, re.I | re.S)
if not m:
    sys.exit(0)
action = urljoin(base_url, html.unescape(m.group(1)))
body = m.group(2)
sc = re.search(r'<input\b[^>]*\bname=["\']session_code["\'][^>]*\bvalue=["\']([^"\']*)["\']', body, re.I)
if not sc:
    sc = re.search(r'<input\b[^>]*\bvalue=["\']([^"\']*)["\'][^>]*\bname=["\']session_code["\']', body, re.I)
session_code = html.unescape(sc.group(1)) if sc else ""
print(f"{action}|{session_code}")
PY
}

# --- 1. Accès sans session ---
echo "== sans session"
HDR_ANON="${TMPDIR_SSO}/anon.hdr"
CODE_ANON="$(curl -sS -o /dev/null -D "${HDR_ANON}" -w '%{http_code}' "${SITE_URL}/")"
LOC_ANON="$(awk 'BEGIN{IGNORECASE=1} /^Location:/{sub(/\r$/,""); sub(/^Location:[[:space:]]*/,""); print; exit}' "${HDR_ANON}")"

if [ "${CODE_ANON}" = "302" ] && [[ "${LOC_ANON}" == "${KEYCLOAK_URL}/realms/${REALM}/protocol/openid-connect/auth"* ]]; then
    echo "accès au site ${CODE_ANON} -> ${LOC_ANON:0:90}…"
else
    echo "ÉCHEC : attendu 302 vers ${KEYCLOAK_URL}/realms/${REALM}/…, reçu ${CODE_ANON} -> ${LOC_ANON:-<aucune>}"
    ERRORS=$((ERRORS + 1))
fi

# --- Fonction de connexion complète pour un utilisateur ---
test_user_login() {
    local user="$1"
    local password="$2"
    local expected_code="$3"
    local jar="${TMPDIR_SSO}/cookies_${user}.txt"
    local login_html="${TMPDIR_SSO}/login_${user}.html"
    local page_html="${TMPDIR_SSO}/page_${user}.html"

    echo "== ${user}"

    # Étape A : GET / en suivant les redirections jusqu'au formulaire Keycloak
    curl -sS -L -c "${jar}" -b "${jar}" -o "${login_html}" "${SITE_URL}/"

    local action_url
    if ! action_url="$(extract_login_action "${login_html}" "${KEYCLOAK_URL}")"; then
        echo "ÉCHEC : formulaire Keycloak (id=\"kc-form-login\") introuvable pour ${user}"
        ERRORS=$((ERRORS + 1))
        return 1
    fi

    # Étape B : POST identifiant + mot de passe vers Keycloak, suivi des redirections
    # (/oauth2/callback -> pose du cookie _portail -> GET / -> forwardAuth -> site)
    local http_code
    http_code="$(curl -sS -L -c "${jar}" -b "${jar}" \
        -o "${page_html}" -w '%{http_code}' \
        --data-urlencode "username=${user}" \
        --data-urlencode "password=${password}" \
        --data-urlencode "credentialId=" \
        "${action_url}")"

    if [ "${expected_code}" = "200" ]; then
        local seen_user seen_groups seen_email
        seen_user="$(extract_ssi_field "${page_html}" "ssi-username")"
        seen_groups="$(extract_ssi_field "${page_html}" "ssi-groups")"
        seen_email="$(extract_ssi_field "${page_html}" "ssi-email")"

        if [ "${http_code}" = "200" ] && [ "${seen_user}" = "${user}" ]; then
            echo "accès au site AUTORISÉ (${seen_user}, groupes ${seen_groups}, email ${seen_email})"
        else
            local kc_err
            kc_err="$(python3 -c 'import re,html,sys; s=open(sys.argv[1],errors="ignore").read(); m=re.search(r"class=\"[^\"]*(?:kc-feedback-text|pf-v5-c-alert__title|alert-error)[^\"]*\"[^>]*>(.*?)</",s,re.S); print(html.unescape(re.sub(r"<[^>]+>","",m.group(1))).strip() if m else "")' "${page_html}")"
            echo "ÉCHEC : attendu 200 avec utilisateur=${user}, reçu HTTP ${http_code} (affiché: '${seen_user}'${kc_err:+, message Keycloak: ${kc_err}})"
            ERRORS=$((ERRORS + 1))
        fi
    elif [ "${expected_code}" = "403" ]; then
        if [ "${http_code}" = "403" ]; then
            echo "accès au site refusé (403)"
        else
            local kc_err
            kc_err="$(python3 -c 'import re,html,sys; s=open(sys.argv[1],errors="ignore").read(); m=re.search(r"class=\"[^\"]*(?:kc-feedback-text|pf-v5-c-alert__title|alert-error)[^\"]*\"[^>]*>(.*?)</",s,re.S); print(html.unescape(re.sub(r"<[^>]+>","",m.group(1))).strip() if m else "")' "${page_html}")"
            echo "ÉCHEC : attendu 403 pour ${user}, reçu HTTP ${http_code}${kc_err:+ (message Keycloak: ${kc_err})}"
            ERRORS=$((ERRORS + 1))
        fi
    fi
}

# --- 2, 3, 4. Connexions d'alice, bob et charlie ---
test_user_login "alice" "${PASS_ALICE}" "200"
test_user_login "bob" "${PASS_BOB}" "200"
test_user_login "charlie" "${PASS_CHARLIE}" "403"

# --- 5. Cas « en-tête forgé » avec la session de bob ---
echo "== en-tête forgé (session de bob + X-Auth-Request-Preferred-Username: alice)"
JAR_BOB="${TMPDIR_SSO}/cookies_bob.txt"
FORGED_HTML="${TMPDIR_SSO}/forged_bob.html"
CODE_FORGED="$(curl -sS -b "${JAR_BOB}" \
    -H "X-Auth-Request-Preferred-Username: alice" \
    -H "X-Auth-Request-Groups: admins-infra" \
    -o "${FORGED_HTML}" -w '%{http_code}' \
    "${SITE_URL}/")"
FORGED_USER="$(extract_ssi_field "${FORGED_HTML}" "ssi-username")"
FORGED_GROUPS="$(extract_ssi_field "${FORGED_HTML}" "ssi-groups")"

if [ "${CODE_FORGED}" = "200" ] && [ "${FORGED_USER}" = "bob" ]; then
    echo "en-tête forgé neutralisé : la page affiche toujours ${FORGED_USER} (groupes ${FORGED_GROUPS})"
else
    echo "ÉCHEC : attendu 200 avec bob (en-tête forgé ignoré), reçu HTTP ${CODE_FORGED} (affiché: '${FORGED_USER}')"
    ERRORS=$((ERRORS + 1))
fi

# --- 6. Déconnexion complète d'alice ---
echo "== déconnexion (alice)"
JAR_ALICE="${TMPDIR_SSO}/cookies_alice.txt"
PAGE_ALICE="${TMPDIR_SSO}/page_alice.html"
LOGOUT_HTML="${TMPDIR_SSO}/logout_alice.html"

LOGOUT_URL="$(extract_logout_href "${PAGE_ALICE}" "${SITE_URL}" 2>/dev/null || true)"
if [ -z "${LOGOUT_URL}" ]; then
    LOGOUT_URL="${SITE_URL}/oauth2/sign_out?rd=http%3A%2F%2Fkeycloak.tp.lan%3A8080%2Frealms%2Ftp%2Fprotocol%2Fopenid-connect%2Flogout%3Fclient_id%3Dportail%26post_logout_redirect_uri%3Dhttp%253A%252F%252Fsite.tp.lan%253A8080%252F"
fi

curl -sS -L -c "${JAR_ALICE}" -b "${JAR_ALICE}" -o "${LOGOUT_HTML}" "${LOGOUT_URL}"

# Si Keycloak 26 demande une confirmation de déconnexion (absence d'id_token_hint), on la valide
CONFIRM_INFO="$(extract_logout_confirm "${LOGOUT_HTML}" "${KEYCLOAK_URL}")"
if [ -n "${CONFIRM_INFO}" ]; then
    CONFIRM_ACTION="${CONFIRM_INFO%%|*}"
    CONFIRM_SC="${CONFIRM_INFO#*|}"
    curl -sS -L -c "${JAR_ALICE}" -b "${JAR_ALICE}" \
        -o "${TMPDIR_SSO}/logout_confirmed.html" \
        --data-urlencode "session_code=${CONFIRM_SC}" \
        --data-urlencode "confirmLogout=Logout" \
        "${CONFIRM_ACTION}"
fi

# Vérification post-déconnexion : 302 sans -L ET formulaire de login avec -L (aucune reconnexion auto)
HDR_AFTER="${TMPDIR_SSO}/after_logout.hdr"
AFTER_HTML="${TMPDIR_SSO}/after_logout.html"
CODE_AFTER="$(curl -sS -o /dev/null -D "${HDR_AFTER}" -b "${JAR_ALICE}" -w '%{http_code}' "${SITE_URL}/")"
curl -sS -L -c "${JAR_ALICE}" -b "${JAR_ALICE}" -o "${AFTER_HTML}" "${SITE_URL}/"

if [ "${CODE_AFTER}" = "302" ] && extract_login_action "${AFTER_HTML}" "${KEYCLOAK_URL}" >/dev/null 2>&1; then
    echo "déconnexion complète vérifiée : ${CODE_AFTER} -> retour au formulaire Keycloak (pas de reconnexion automatique)"
else
    echo "ÉCHEC : après déconnexion, attendu 302 + formulaire Keycloak (reçu HTTP ${CODE_AFTER})"
    ERRORS=$((ERRORS + 1))
fi

echo "--------------------------------------------------------------------------------"
if [ "${ERRORS}" -eq 0 ]; then
    echo "RÉSULTAT : SUCCÈS — Tous les scénarios SSO (OIDC + forwardAuth) sont conformes."
    exit 0
else
    echo "RÉSULTAT : ÉCHEC — ${ERRORS} contrôle(s) en erreur."
    exit 1
fi
