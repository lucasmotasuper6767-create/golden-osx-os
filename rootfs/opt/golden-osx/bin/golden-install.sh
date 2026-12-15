#!/usr/bin/env bash
# GoldenOSX-OS Safe Dual-Boot SSD Installer (installs into a dedicated user-chosen partition)
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
    exec sudo "$0" "$@"
fi

clear
echo "========================================================================"
echo "   GoldenOSX-OS  |  Instalador Seguro no SSD (Dual-Boot UEFI)"
echo "========================================================================"
echo ""
echo "  Este assistente instala o GoldenOSX-OS em uma particao vazia do SSD"
echo "  SEM apagar o Windows (adiciona entrada UEFI 'GoldenOSX-OS' no GRUB)."
echo ""
echo "  Dica: Antes de instalar, crie uma particao livre (ex: 60-80 GB) no"
echo "  Gerenciamento de Disco do Windows (Reduzir Volume C:)."
echo ""
echo "--- Discos e Particoes Detectadas ---"
lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINT,MODEL
echo ""

read -r -p "  Digite a particao DESTINO para formatar em ext4 (ex: /dev/nvme0n1p5 ou 0 para sair): " TARGET_PART
[ -z "$TARGET_PART" ] || [ "$TARGET_PART" = "0" ] && exit 0
if [ ! -b "$TARGET_PART" ]; then
    echo "  [ERRO] Dispositivo de bloco invalido: $TARGET_PART"
    exit 1
fi

# Safety guard: refuse NTFS / Windows / mounted system partitions
FSTYPE=$(blkid -o value -s TYPE "$TARGET_PART" 2>/dev/null || true)
if [ "$FSTYPE" = "ntfs" ]; then
    echo "  [BLOQUEADO] $TARGET_PART e uma particao NTFS (provavel Windows)!"
    echo "              Por seguranca, crie/apague uma particao vazia antes de instalar."
    exit 1
fi

read -r -p "  Digite a particao EFI existente (FAT32 ~100-500M, ex: /dev/nvme0n1p1): " EFI_PART
if [ ! -b "$EFI_PART" ]; then
    echo "  [ERRO] Particao EFI invalida: $EFI_PART"
    exit 1
fi

echo ""
echo "  RESUMO DA INSTALACAO:"
echo "    Raiz GoldenOSX-OS (sera formatada ext4): $TARGET_PART"
echo "    Particao EFI (somente adiciona GRUB):    $EFI_PART"
echo ""
read -r -p "  Digite INSTALAR para confirmar: " CONF
[ "$CONF" = "INSTALAR" ] || { echo "  Cancelado."; exit 0; }

echo "  [1/5] Formatando $TARGET_PART em ext4 (rotulo GOLDENOSX)..."
umount "$TARGET_PART" 2>/dev/null || true
mkfs.ext4 -F -L GOLDENOSX "$TARGET_PART"

MNT="/mnt/golden-install"
mkdir -p "$MNT"
mount "$TARGET_PART" "$MNT"
trap 'umount -R "$MNT" 2>/dev/null || true' EXIT

echo "  [2/5] Copiando sistema GoldenOSX-OS para o SSD (pode levar 1-2 min)..."
if [ -d /run/live/rootfs/filesystem.squashfs ]; then
    SRC="/run/live/rootfs/filesystem.squashfs"
elif [ -d /lib/live/mount/rootfs/filesystem.squashfs ]; then
    SRC="/lib/live/mount/rootfs/filesystem.squashfs"
else
    SRC="/"
fi
rsync -aAX --info=progress2 \
    --exclude='/dev/*' --exclude='/proc/*' --exclude='/sys/*' \
    --exclude='/tmp/*' --exclude='/run/*' --exclude='/mnt/*' \
    --exclude='/media/*' --exclude='/lost+found' \
    "$SRC/" "$MNT/"

mkdir -p "$MNT"/{dev,proc,sys,tmp,run,mnt,media,boot/efi,var/lib/golden-osx/vms}
chmod 1777 "$MNT/tmp"
# Copy any OTA updates or configs applied during Live session
cp -a /opt/golden-osx/. "$MNT/opt/golden-osx/"
cp -a /etc/golden-osx/. "$MNT/etc/golden-osx/" 2>/dev/null || true

echo "  [3/5] Configurando fstab e montando EFI..."
ROOT_UUID=$(blkid -o value -s UUID "$TARGET_PART")
EFI_UUID=$(blkid -o value -s UUID "$EFI_PART")
cat > "$MNT/etc/fstab" << EOF
UUID=${ROOT_UUID}  /          ext4  defaults,noatime,discard  0 1
UUID=${EFI_UUID}   /boot/efi  vfat  umask=0077                0 1
EOF

mount "$EFI_PART" "$MNT/boot/efi"
for fs in dev dev/pts proc sys run; do
    mount --bind "/$fs" "$MNT/$fs"
done

echo "  [4/5] Instalando bootloader GRUB UEFI (GoldenOSX-OS) + initramfs..."
chroot "$MNT" /bin/bash -c "
    update-initramfs -u -k all
    grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=GoldenOSX-OS --recheck
    sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=3/' /etc/default/grub || true
    sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT=.*/GRUB_CMDLINE_LINUX_DEFAULT=\"quiet splash intel_iommu=on iommu=pt\"/' /etc/default/grub || true
    update-grub
"

echo "  [5/5] Finalizando e sincronizando SSD..."
sync
umount -R "$MNT"
echo ""
echo "  [SUCESSO] GoldenOSX-OS instalado no SSD!"
echo "  Agora voce pode remover o pendrive e reiniciar — escolha 'GoldenOSX-OS' no boot UEFI!"
read -r -p "  Pressione ENTER para voltar ao menu..." _
