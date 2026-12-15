#!/usr/bin/env bash
# GoldenOSX-OS OTA Auto-Updater (GitHub Releases / main branch)
set -u

REPO_CONF="/etc/golden-osx/repo.conf"
LOCAL_VER_FILE="/opt/golden-osx/VERSION"
GITHUB_REPO="lucasmotasuper6767-create/golden-osx-os"
GITHUB_BRANCH="main"

[ -f "$REPO_CONF" ] && source "$REPO_CONF"
if [ -z "${GITHUB_REPO:-}" ] || [[ "$GITHUB_REPO" == *"CONFIGURE_ME"* ]]; then
    GITHUB_REPO="lucasmotasuper6767-create/golden-osx-os"
fi

LOCAL_VER="1.0.0"
[ -f "$LOCAL_VER_FILE" ] && LOCAL_VER=$(tr -d ' \r\n' < "$LOCAL_VER_FILE")

if [ -z "${GITHUB_REPO:-}" ] || [[ "$GITHUB_REPO" == *"CONFIGURE_ME"* ]]; then
    [ "${1:-}" = "--check-boot" ] && exit 0
    echo "  [!] Repositorio GitHub nao configurado em $REPO_CONF."
    read -r -p "  Informe owner/repo (ex: lucas/golden-osx-os): " new_repo
    if [ -n "$new_repo" ]; then
        echo "GITHUB_REPO=\"$new_repo\"" | sudo tee "$REPO_CONF" >/dev/null
        echo "GITHUB_BRANCH=\"main\"" | sudo tee -a "$REPO_CONF" >/dev/null
        GITHUB_REPO="$new_repo"
    else
        exit 1
    fi
fi

ver_gt() {
    [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" = "$1" ]
}

fetch_remote_version() {
    local raw_url="https://raw.githubusercontent.com/${GITHUB_REPO}/${GITHUB_BRANCH}/VERSION"
    curl -fsSL --connect-timeout 3 --max-time 6 "$raw_url" 2>/dev/null | tr -d ' \r\n' || true
}

apply_update() {
    local remote_ver="$1"
    local tmpdir
    tmpdir=$(mktemp -d /tmp/golden-ota.XXXXXX)
    trap 'rm -rf "$tmpdir"' EXIT

    echo ""
    echo "  ==> Baixando atualizacao GoldenOSX-OS v${remote_ver} de ${GITHUB_REPO}..."

    # 1. Try latest Release ota-bundle.tar.gz first (includes updated scripts + optional engine),
    #    fallback to GitHub main branch tarball (instant script/TUI updates!).
    local rel_url="https://github.com/${GITHUB_REPO}/releases/latest/download/golden-osx-ota.tar.gz"
    local main_url="https://github.com/${GITHUB_REPO}/archive/refs/heads/${GITHUB_BRANCH}.tar.gz"

    if curl -fsSL --connect-timeout 5 --max-time 180 "$rel_url" -o "$tmpdir/ota.tar.gz" 2>/dev/null; then
        echo "  [OK] Pacote OTA de Release baixado!"
        mkdir -p "$tmpdir/ext"
        tar -xzf "$tmpdir/ota.tar.gz" -C "$tmpdir/ext"
        if [ -d "$tmpdir/ext/rootfs" ]; then
            sudo cp -a "$tmpdir/ext/rootfs/." /
        elif [ -d "$tmpdir/ext/opt/golden-osx" ]; then
            sudo cp -a "$tmpdir/ext/opt/golden-osx/." /opt/golden-osx/
        fi
    elif curl -fsSL --connect-timeout 5 --max-time 60 "$main_url" -o "$tmpdir/main.tar.gz"; then
        echo "  [OK] Pacote da branch ${GITHUB_BRANCH} baixado!"
        mkdir -p "$tmpdir/ext"
        tar -xzf "$tmpdir/main.tar.gz" -C "$tmpdir/ext" --strip-components=1
        if [ -d "$tmpdir/ext/rootfs" ]; then
            sudo cp -a "$tmpdir/ext/rootfs/." /
        fi
    else
        echo "  [ERRO] Falha ao baixar atualizacao. Verifique sua conexao Wi-Fi/Rede."
        return 1
    fi

    echo "$remote_ver" | sudo tee "$LOCAL_VER_FILE" >/dev/null
    sudo chmod +x /opt/golden-osx/bin/* /opt/golden-osx/sys/* 2>/dev/null || true
    sudo systemctl daemon-reload 2>/dev/null || true
    sudo systemctl restart golden-throttle.service 2>/dev/null || true
    echo ""
    echo "  [SUCESSO] GoldenOSX-OS atualizado para v${remote_ver}!"
    if [ -d /run/live/medium ] || [ -d /lib/live/mount/medium ]; then
        echo "  [NOTA LIVE USB] No pendrive Live, esta atualizacao fica na RAM nesta sessao."
        echo "                  Para salvar permanentemente, instale no SSD ([6]) ou grave a ISO v${remote_ver}."
    fi
    echo "  Reiniciando painel..."
    sleep 1.5
    return 0
}

case "${1:-manual}" in
    --check-boot)
        REMOTE_VER=$(fetch_remote_version)
        if [ -z "$REMOTE_VER" ]; then
            exit 0
        fi
        if ver_gt "$REMOTE_VER" "$LOCAL_VER"; then
            clear
            echo "========================================================================"
            echo "   GoldenOSX-OS  |  ATUALIZACAO DISPONIVEL!"
            echo "========================================================================"
            echo ""
            echo "  Versao instalada:  v${LOCAL_VER}"
            echo "  Nova versao:       v${REMOTE_VER}  (${GITHUB_REPO})"
            echo ""
            read -r -p "  Deseja atualizar o GoldenOSX-OS agora antes de iniciar? [S/n]: " ans
            if [ -z "$ans" ] || [[ "$ans" =~ ^[sSyY]$ ]]; then
                if apply_update "$REMOTE_VER"; then
                    exit 42
                fi
            fi
        fi
        exit 0
        ;;
    manual|--apply)
        echo "  Verificando atualizacoes em ${GITHUB_REPO} (atual: v${LOCAL_VER})..."
        REMOTE_VER=$(fetch_remote_version)
        if [ -z "$REMOTE_VER" ]; then
            echo "  [!] Sem acesso a internet ou repositorio indisponivel."
            echo "      Configure o Wi-Fi em [3] Wi-Fi / Rede e tente novamente."
            exit 1
        fi
        if ver_gt "$REMOTE_VER" "$LOCAL_VER"; then
            echo "  [!] Nova versao encontrada: v${REMOTE_VER} (atual: v${LOCAL_VER})"
            read -r -p "  Confirmar atualizacao agora? [S/n]: " ans
            if [ -z "$ans" ] || [[ "$ans" =~ ^[sSyY]$ ]]; then
                apply_update "$REMOTE_VER" && exit 42
            fi
        else
            echo "  [OK] Voce ja esta na versao mais recente (v${LOCAL_VER})!"
            read -r -p "  Deseja forcar reinstalacao dos scripts mais recentes da branch ${GITHUB_BRANCH}? [s/N]: " f_ans
            if [[ "$f_ans" =~ ^[sSyY]$ ]]; then
                apply_update "$REMOTE_VER" && exit 42
            fi
        fi
        ;;
esac
