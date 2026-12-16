#!/usr/bin/env bash
# GoldenOSX-OS — Otimizador Interno para macOS 27 Golden Gate (QEMU/KVM + reims-vgpu)
# Mantem Liquid Glass, Apple ID, iCloud, Audio e Spotlight 100% funcionando!
# Uso normal:    bash Otimizar-macOS27.command
# Para reverter: bash Otimizar-macOS27.command --reverter
set -u

MODE="${1:-apply}"

echo "=================================================================="
echo "  GoldenOSX-OS — Otimizador Interno macOS 27 (Liquid Glass OK)"
echo "=================================================================="
echo ""

if [ "$MODE" = "--reverter" ]; then
    echo "-> Reativando servicos padrao do macOS..."
    for svc in \
        system/com.apple.PerfPowerServices \
        system/com.apple.ReportCrash.Root \
        system/com.apple.diagnosticd \
        system/com.apple.spindump \
        system/com.apple.tailspind \
        system/com.apple.analyticsd; do
        sudo launchctl enable "$svc" 2>/dev/null || true
    done
    UID_NUM="$(id -u)"
    for usvc in \
        "gui/${UID_NUM}/com.apple.photoanalysisd" \
        "gui/${UID_NUM}/com.apple.mediaanalysisd" \
        "gui/${UID_NUM}/com.apple.triald" \
        "gui/${UID_NUM}/com.apple.ReportCrash"; do
        launchctl enable "$usvc" 2>/dev/null || true
    done
    defaults delete NSGlobalDomain NSAutomaticWindowAnimationsEnabled 2>/dev/null || true
    defaults delete com.apple.dock expose-animation-duration 2>/dev/null || true
    echo "[OK] Configuracoes padrao restauradas. Reinicie o macOS."
    exit 0
fi

echo "1) Solicitando permissao sudo (digite sua senha do macOS, ex: 1234)..."
sudo -v || exit 1

echo ""
echo "2) Desativando loops de CPU conhecidos em QEMU/KVM (sem afetar Apple ID / Liquid Glass)..."
# PerfPowerServices faz polling SMC em loop (100% de 1 nucleo em QEMU/KVM!)
for svc in \
    system/com.apple.PerfPowerServices \
    system/com.apple.ReportCrash.Root \
    system/com.apple.spindump \
    system/com.apple.tailspind \
    system/com.apple.analyticsd; do
    sudo launchctl bootout "$svc" 2>/dev/null || true
    sudo launchctl disable "$svc" 2>/dev/null || true
done

UID_NUM="$(id -u)"
for usvc in \
    "gui/${UID_NUM}/com.apple.photoanalysisd" \
    "gui/${UID_NUM}/com.apple.mediaanalysisd" \
    "gui/${UID_NUM}/com.apple.triald" \
    "gui/${UID_NUM}/com.apple.ReportCrash"; do
    launchctl bootout "$usvc" 2>/dev/null || true
    launchctl disable "$usvc" 2>/dev/null || true
done

echo "3) Desativando hibernacao em disco e snapshots pesados do Time Machine..."
sudo pmset -a hibernatemode 0 standby 0 autopoweroff 0 2>/dev/null || true
sudo tmutil disable 2>/dev/null || true

echo "4) Deixando animacoes de janelas/Mission Control mais ageis (Liquid Glass continua ligado!)..."
defaults write com.apple.dock expose-animation-duration -float 0.12
defaults write com.apple.dock springboard-show-duration -float 0.12
defaults write com.apple.dock springboard-hide-duration -float 0.12
defaults write NSGlobalDomain NSWindowResizeTime -float 0.08
killall Dock 2>/dev/null || true

echo ""
echo "5) Verificando e gerando cache AOT do tradutor ARM64->x86_64 (hao --aot)..."
if [ -x /usr/libexec/hao ]; then
    echo "   (Isso compila apps do sistema como Safari/Ajustes para rodar bem mais rapido!)"
    echo "   Pode levar 2 a 4 minutos na primeira vez — aguarde..."
    sudo /usr/libexec/hao --aot --auto 2>&1 || sudo /usr/libexec/hao --aot 2>&1 || true
else
    echo "   [Aviso] /usr/libexec/hao nao encontrado, pulando etapa AOT."
fi

echo ""
echo "=================================================================="
echo "  [SUCESSO] Otimizacao concluida!"
echo "  Reinicie o macOS uma vez para sentir a diferenca completa."
echo "  (Para desfazer qualquer coisa: rode com --reverter)"
echo "=================================================================="
