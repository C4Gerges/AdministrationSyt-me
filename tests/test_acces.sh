#!/bin/bash
# =============================================================================
# TP2 — Étape 5 : Script de test automatisé SSH (par clé) et élévation sudo
# =============================================================================
# Usage :
#   ./tests/test_acces.sh [fqdn_cible]
# Exemple :
#   ./tests/test_acces.sh
#   ./tests/test_acces.sh vm1.tp.lan
#
# Retourne 0 si tous les profils respectent exactement la matrice attendue, 1 sinon.
set -uo pipefail

TARGET_HOST="${1:-$(hostname -f)}"
KEY_PREFIX="${HOME}/.ssh/tp2_"

SSH_OPTS=(
    -o BatchMode=yes
    -o StrictHostKeyChecking=no
    -o UserKnownHostsFile=/dev/null
    -o ConnectTimeout=5
    -o IdentitiesOnly=yes
    -o PasswordAuthentication=no
    -o PreferredAuthentications=publickey
    -o LogLevel=ERROR
)

# Définition de la matrice attendue : "utilisateur:groupe:ssh_attendu:sudo_attendu"
PROFILES=(
    "alice:admins-infra:AUTORISE:AUTORISE"
    "bob:devs:AUTORISE:REFUSE"
    "charlie:stagiaires:REFUSE:N/A"
)

echo "=========================================================================================="
echo " Test des règles d'accès FreeIPA (HBAC + sudo) sur : ${TARGET_HOST}"
echo "=========================================================================================="
printf "%-12s | %-14s | %-18s | %-18s | %-10s\n" \
    "Utilisateur" "Groupe" "SSH (obs/att)" "sudo (obs/att)" "Statut"
echo "-------------+----------------+--------------------+--------------------+-----------"

TOTAL_ERRORS=0

for entry in "${PROFILES[@]}"; do
    IFS=':' read -r user group expected_ssh expected_sudo <<< "${entry}"
    key_file="${KEY_PREFIX}${user}"

    if [ ! -f "${key_file}" ]; then
        printf "%-12s | %-14s | %-18s | %-18s | %-10s\n" \
            "${user}" "${group}" "CLE ABSENTE" "CLE ABSENTE" "ECHEC"
        TOTAL_ERRORS=$((TOTAL_ERRORS + 1))
        continue
    fi

    # 1. Test de connexion SSH par clé publique (récupérée via SSSD / LDAP)
    ssh_out="$(ssh "${SSH_OPTS[@]}" -i "${key_file}" "${user}@${TARGET_HOST}" "id -un" 2>/dev/null)"
    ssh_rc=$?

    if [ "${ssh_rc}" -eq 0 ] && [ "${ssh_out}" = "${user}" ]; then
        actual_ssh="AUTORISE"
    else
        actual_ssh="REFUSE"
    fi

    # 2. Test d'élévation sudo non interactive (uniquement si SSH a réussi)
    if [ "${actual_ssh}" = "AUTORISE" ]; then
        sudo_out="$(ssh "${SSH_OPTS[@]}" -i "${key_file}" "${user}@${TARGET_HOST}" "sudo -n id -u" 2>/dev/null)"
        sudo_rc=$?
        if [ "${sudo_rc}" -eq 0 ] && [ "${sudo_out}" = "0" ]; then
            actual_sudo="AUTORISE"
        else
            actual_sudo="REFUSE"
        fi
    else
        actual_sudo="N/A"
    fi

    # 3. Comparaison avec la matrice attendue
    if [ "${actual_ssh}" = "${expected_ssh}" ] && [ "${actual_sudo}" = "${expected_sudo}" ]; then
        status="OK"
    else
        status="ECHEC"
        TOTAL_ERRORS=$((TOTAL_ERRORS + 1))
    fi

    printf "%-12s | %-14s | %-18s | %-18s | %-10s\n" \
        "${user}" "${group}" "${actual_ssh}/${expected_ssh}" "${actual_sudo}/${expected_sudo}" "${status}"
done

echo "=========================================================================================="
if [ "${TOTAL_ERRORS}" -eq 0 ]; then
    echo "RÉSULTAT : SUCCÈS — Tous les profils sont conformes aux règles HBAC et sudo."
    exit 0
else
    echo "RÉSULTAT : ÉCHEC — ${TOTAL_ERRORS} profil(s) non conforme(s)."
    echo "Pistes : vérifiez 'sudo sss_cache -E && sudo systemctl restart sssd' et 'ipa hbactest'."
    exit 1
fi
