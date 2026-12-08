#!/usr/bin/env bash
#
# Provisiona uma máquina Ubuntu para hospedar um GitHub Actions Runner
# que fará o deploy do projeto linux-server-monitor.
#
# Suporte: Ubuntu 22.04 LTS e Ubuntu 24.04 LTS.
# Execute como root: sudo ./setup-runner.sh
#
# O script NÃO baixa, configura nem registra o GitHub Actions Runner.
# Essa etapa é manual e deve usar as instruções geradas pelo próprio GitHub.

set -Eeuo pipefail

# ---------------------------------------------------------------------------
# Configurações
# ---------------------------------------------------------------------------

RUNNER_USER="runner"
RUNNER_HOME="/home/${RUNNER_USER}"
RUNNER_DIR="${RUNNER_HOME}/actions-runner"

APP_DIR="${RUNNER_HOME}/linux-server-monitor"
VENV_DIR="${RUNNER_HOME}/linux-server-monitor-venv"

SERVICE_NAME="linux-server-monitor"
SERVICE_DIR="${RUNNER_HOME}/.config/systemd/user"
SERVICE_FILE="${SERVICE_DIR}/${SERVICE_NAME}.service"

PYTHON_VERSION="3.11"

# ---------------------------------------------------------------------------
# Funções auxiliares
# ---------------------------------------------------------------------------

log() {
    printf '\n[INFO] %s\n' "$*"
}

warn() {
    printf '\n[AVISO] %s\n' "$*" >&2
}

die() {
    printf '\n[ERRO] %s\n' "$*" >&2
    exit 1
}

command -v apt-get >/dev/null 2>&1 ||
    die "Este script requer um sistema baseado em APT."

# ---------------------------------------------------------------------------
# 1. Verificações iniciais
# ---------------------------------------------------------------------------

if [[ "${EUID}" -ne 0 ]]; then
    die "Execute como root: sudo $0"
fi

[[ -r /etc/os-release ]] ||
    die "Não foi possível identificar a distribuição Linux."

# shellcheck disable=SC1091
source /etc/os-release

[[ "${ID:-}" == "ubuntu" ]] ||
    die "Distribuição não suportada: ${PRETTY_NAME:-desconhecida}. Use Ubuntu 22.04 ou 24.04 LTS."

case "${VERSION_ID:-}" in
    "22.04"|"24.04")
        ;;
    *)
        die "Versão não suportada: ${VERSION_ID:-desconhecida}. Use Ubuntu 22.04 ou 24.04 LTS."
        ;;
esac

log "Sistema identificado: ${PRETTY_NAME}"
log "Arquitetura: $(dpkg --print-architecture)"

# ---------------------------------------------------------------------------
# 2. Instalação de ferramentas e Python 3.11
# ---------------------------------------------------------------------------

log "Atualizando os índices de pacotes..."

apt-get update

log "Instalando ferramentas básicas..."

DEBIAN_FRONTEND=noninteractive apt-get install -y \
    ca-certificates \
    curl \
    git \
    rsync \
    tar \
    unzip \
    wget \
    software-properties-common

log "Adicionando o PPA Deadsnakes para disponibilizar Python ${PYTHON_VERSION}..."

if ! grep -Rqs "ppa.launchpadcontent.net/deadsnakes/ppa" \
    /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null; then
    add-apt-repository -y ppa:deadsnakes/ppa
fi

apt-get update

log "Instalando Python ${PYTHON_VERSION} e suporte a ambientes virtuais..."

DEBIAN_FRONTEND=noninteractive apt-get install -y \
    "python${PYTHON_VERSION}" \
    "python${PYTHON_VERSION}-venv"

PYTHON_BIN="$(command -v "python${PYTHON_VERSION}")"

[[ -x "${PYTHON_BIN}" ]] ||
    die "Python ${PYTHON_VERSION} não foi encontrado após a instalação."

log "Python instalado: $(${PYTHON_BIN} --version) (${PYTHON_BIN})"

# ---------------------------------------------------------------------------
# 3. Criação ou validação do usuário runner
# ---------------------------------------------------------------------------

log "Preparando o usuário ${RUNNER_USER}..."

if id "${RUNNER_USER}" >/dev/null 2>&1; then
    EXISTING_HOME="$(getent passwd "${RUNNER_USER}" | cut -d: -f6)"

    [[ "${EXISTING_HOME}" == "${RUNNER_HOME}" ]] ||
        die "O usuário ${RUNNER_USER} já existe, mas seu diretório pessoal é ${EXISTING_HOME}. Esperado: ${RUNNER_HOME}."
else
    useradd --create-home --home-dir "${RUNNER_HOME}" --shell /bin/bash "${RUNNER_USER}"
fi

usermod --shell /bin/bash "${RUNNER_USER}"

RUNNER_GROUP="$(id -gn "${RUNNER_USER}")"
RUNNER_UID="$(id -u "${RUNNER_USER}")"

# ---------------------------------------------------------------------------
# 4. Criação dos diretórios
# ---------------------------------------------------------------------------

log "Criando os diretórios do Runner e da aplicação..."

install -d -o "${RUNNER_USER}" -g "${RUNNER_GROUP}" -m 0755 \
    "${RUNNER_DIR}" \
    "${APP_DIR}" \
    "${SERVICE_DIR}"

# ---------------------------------------------------------------------------
# 5. Criação do ambiente virtual
# ---------------------------------------------------------------------------

log "Preparando o ambiente virtual Python..."

if [[ -x "${VENV_DIR}/bin/python" ]]; then
    EXISTING_PYTHON_VERSION="$(
        "${VENV_DIR}/bin/python" -c \
            'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")'
    )"

    [[ "${EXISTING_PYTHON_VERSION}" == "${PYTHON_VERSION}" ]] ||
        die "Já existe um ambiente virtual em ${VENV_DIR}, mas ele usa Python ${EXISTING_PYTHON_VERSION}. Remova-o ou ajuste-o manualmente antes de continuar."
else
    runuser -u "${RUNNER_USER}" -- \
        "${PYTHON_BIN}" -m venv "${VENV_DIR}"
fi

runuser -u "${RUNNER_USER}" -- \
    "${VENV_DIR}/bin/python" -m pip install --upgrade pip

# ---------------------------------------------------------------------------
# 6. Criação do serviço systemd --user
# ---------------------------------------------------------------------------

log "Criando o serviço systemd ${SERVICE_NAME}..."

if [[ -f "${SERVICE_FILE}" ]] &&
   ! grep -qF "WorkingDirectory=%h/linux-server-monitor" "${SERVICE_FILE}"; then
    warn "Já existe um serviço diferente em ${SERVICE_FILE}. Salvando uma cópia em ${SERVICE_FILE}.bak"
    [[ -e "${SERVICE_FILE}.bak" ]] ||
        cp -a "${SERVICE_FILE}" "${SERVICE_FILE}.bak"
fi

cat > "${SERVICE_FILE}" <<EOF
[Unit]
Description=Linux Server Monitor Django Application
After=network.target

[Service]
Type=simple
WorkingDirectory=%h/linux-server-monitor
ExecStart=%h/linux-server-monitor-venv/bin/python manage.py runserver 0.0.0.0:8000 --noreload
Restart=always
RestartSec=3

[Install]
WantedBy=default.target
EOF

chown "${RUNNER_USER}:${RUNNER_GROUP}" "${SERVICE_FILE}"
chmod 0644 "${SERVICE_FILE}"

# ---------------------------------------------------------------------------
# 7. Ativação do lingering e configuração do systemd do usuário
# ---------------------------------------------------------------------------

log "Habilitando lingering para ${RUNNER_USER}..."

loginctl enable-linger "${RUNNER_USER}"

LINGER_STATUS="$(loginctl show-user "${RUNNER_USER}" -p Linger --value)"

[[ "${LINGER_STATUS}" == "yes" ]] ||
    die "Não foi possível habilitar lingering para ${RUNNER_USER}."

log "Aguardando o barramento systemd do usuário..."

RUNTIME_DIR="/run/user/${RUNNER_UID}"
USER_BUS="${RUNTIME_DIR}/bus"

for attempt in $(seq 1 20); do
    if [[ -S "${USER_BUS}" ]]; then
        break
    fi
    sleep 1
done

[[ -S "${USER_BUS}" ]] ||
    die "O barramento ${USER_BUS} não apareceu. Verifique o systemd/logind da máquina."

log "Recarregando e habilitando o serviço no systemd do usuário..."

runuser -u "${RUNNER_USER}" -- \
    env \
        XDG_RUNTIME_DIR="${RUNTIME_DIR}" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=${USER_BUS}" \
        systemctl --user daemon-reload

runuser -u "${RUNNER_USER}" -- \
    env \
        XDG_RUNTIME_DIR="${RUNTIME_DIR}" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=${USER_BUS}" \
        systemctl --user enable "${SERVICE_NAME}.service"

# ---------------------------------------------------------------------------
# 8. Permissões finais
# ---------------------------------------------------------------------------

log "Ajustando permissões dos diretórios..."

chown -R "${RUNNER_USER}:${RUNNER_GROUP}" \
    "${RUNNER_DIR}" \
    "${APP_DIR}" \
    "${VENV_DIR}" \
    "${SERVICE_DIR}"

# ---------------------------------------------------------------------------
# 9. Resumo e instruções manuais para o GitHub Actions Runner
# ---------------------------------------------------------------------------

printf '\n'
printf '%s\n' "============================================================"
printf '%s\n' " Provisionamento concluído"
printf '%s\n' "============================================================"
printf 'Sistema:          %s\n' "${PRETTY_NAME}"
printf 'Usuário:          %s (UID %s)\n' "${RUNNER_USER}" "${RUNNER_UID}"
printf 'Python:           %s\n' "$("${PYTHON_BIN}" --version)"
printf 'Diretório Runner: %s\n' "${RUNNER_DIR}"
printf 'Aplicação:        %s\n' "${APP_DIR}"
printf 'Ambiente virtual: %s\n' "${VENV_DIR}"
printf 'Serviço:          %s\n' "${SERVICE_NAME}.service"
printf 'Lingering:        %s\n' "${LINGER_STATUS}"
printf '%s\n' "============================================================"
printf '\n'

cat <<EOF
PRÓXIMA ETAPA — CONFIGURAÇÃO MANUAL DO GITHUB ACTIONS RUNNER

1. Entre no GitHub e abra o repositório que receberá o Runner.
2. Acesse Settings > Actions > Runners.
3. Clique em New self-hosted runner.
4. Selecione Linux e a arquitetura correspondente à máquina.
5. Siga os comandos apresentados pelo próprio GitHub para baixar,
   extrair e configurar o Runner.

   Execute os comandos de configuração como o usuário '${RUNNER_USER}',
   dentro deste diretório:

       ${RUNNER_DIR}

   Para entrar nessa conta:

       su - ${RUNNER_USER}
       cd ${RUNNER_DIR}

6. Depois da configuração, inicie o Runner com:

       ./run.sh

   Mantenha esse processo em execução enquanto quiser que a máquina
   receba jobs do GitHub Actions.

IMPORTANTE:
- Não compartilhe o token temporário exibido pelo GitHub.
- Este script não inicia o Django. O workflow de deploy fará isso
  depois de copiar o código e instalar as dependências.
- O serviço systemd já está criado e habilitado, mas só poderá iniciar
  quando o repositório e o ambiente virtual estiverem preparados.
- O workflow precisa executar como '${RUNNER_USER}' para que
  systemctl --user controle este serviço.
- O serviço usa Django runserver na porta 8000; isso é adequado para
  demonstração, não para produção.

Depois de configurar o Runner, confirme no GitHub que ele aparece Online.
EOF
