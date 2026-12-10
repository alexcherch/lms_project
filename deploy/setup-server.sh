#!/usr/bin/env bash
set -euo pipefail

DEPLOY_USER="${DEPLOY_USER:-cherch37}"
APP_DIR="${APP_DIR:-/opt/lms}"

if [[ "${EUID}" -ne 0 ]]; then
    echo "Запустите скрипт через sudo: sudo bash deploy/setup-server.sh" >&2
    exit 1
fi

if ! command -v docker >/dev/null 2>&1; then
    apt-get update
    apt-get install -y docker.io docker-compose-v2
fi

systemctl enable --now docker

if ! id "${DEPLOY_USER}" >/dev/null 2>&1; then
    echo "Пользователь ${DEPLOY_USER} не найден" >&2
    exit 1
fi

usermod -aG docker "${DEPLOY_USER}"

install -d -o "${DEPLOY_USER}" -g "${DEPLOY_USER}" "${APP_DIR}"
install -d -o "${DEPLOY_USER}" -g "${DEPLOY_USER}" "${APP_DIR}/deploy"

ufw allow 22/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable

echo "Готово: Docker включён, ${DEPLOY_USER} добавлен в группу docker."
echo "Перелогиньтесь по SSH, чтобы новая группа применилась."
