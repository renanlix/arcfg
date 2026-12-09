#!/usr/bin/env bash
set -euo pipefail
grep -q '^ID=fedora$' /etc/os-release || { echo "Este script é só para Fedora."; exit 1; }
[[ $EUID -eq 0 ]] || exec sudo -E bash "$0" "$@"

REBOOT=0
log()  { printf '[*] %s\n' "$*"; }
skip() { printf '[=] %s — já aplicado\n' "$*"; }
need() { rpm -q --quiet "$1"; }

install_pkgs() {
  local m=() p
  for p in "$@"; do need "$p" || m+=("$p"); done
  if ((${#m[@]})); then log "Instalando: ${m[*]}"; dnf install -y "${m[@]}"; else skip "pacotes: $*"; fi
}

remove_prefixes() {
  local re="^($(IFS='|'; echo "$*"))" f=()
  mapfile -t f < <(rpm -qa --qf '%{NAME}\n' | grep -E "$re" | sort -u || true)
  if ((${#f[@]})); then log "Removendo: ${f[*]}"; dnf remove -y "${f[@]}"; else skip "remoção: $*"; fi
}

update() {
  local rc=0
  dnf check-update --refresh -q >/dev/null || rc=$?
  case $rc in
    0)   skip "sistema atualizado" ;;
    100) log "Atualizando e reiniciando (rode o script de novo após o boot)"
         dnf upgrade -y; systemctl reboot; exit 0 ;;
    *)   log "Falha ao verificar atualizações (código $rc), seguindo" ;;
  esac
}

rpmfusion() {
  local v repo todo=()
  v=$(rpm -E %fedora)
  for repo in free nonfree; do
    need "rpmfusion-$repo-release" || todo+=("https://mirrors.rpmfusion.org/$repo/fedora/rpmfusion-$repo-release-$v.noarch.rpm")
  done
  if ((${#todo[@]})); then log "Adicionando RPM Fusion"; dnf install -y "${todo[@]}"; else skip "RPM Fusion"; fi
}

boot_timeout() {
  if grep -q '^GRUB_TIMEOUT=2$' /etc/default/grub; then skip "boot timeout 2s"; return; fi
  log "Definindo boot timeout para 2s"
  if grep -q '^GRUB_TIMEOUT=' /etc/default/grub; then
    sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=2/' /etc/default/grub
  else
    echo 'GRUB_TIMEOUT=2' >> /etc/default/grub
  fi
  grub2-mkconfig -o /boot/grub2/grub.cfg
}

secure_boot() {
  mokutil --sb-state 2>/dev/null | grep -qi 'SecureBoot enabled' || { skip "Secure Boot desativado"; return; }
  local key=/etc/pki/akmods/certs/public_key.der
  [[ -f $key ]] || { log "Gerando chave MOK"; kmodgenca -a; }
  if mokutil --test-key "$key" 2>/dev/null | grep -q 'is already enrolled'; then
    skip "chave MOK registrada"
  else
    log "Defina uma senha para registrar a chave MOK (será pedida no próximo boot)"
    mokutil --import "$key"
    REBOOT=1
  fi
}

nvidia() {
  install_pkgs akmod-nvidia xorg-x11-drv-nvidia-cuda
  secure_boot
}

update
rpmfusion
remove_prefixes libreoffice firefox thunderbird nheko
boot_timeout

gpus=$(lspci -nn 2>/dev/null | grep -iE 'vga|3d controller|display controller' || true)
if grep -qi nvidia <<<"$gpus" || ! grep -qiE 'amd|\bati\b|radeon|intel' <<<"$gpus"; then
  nvidia
else
  log "GPU AMD/Intel sem NVIDIA, driver não instalado"
fi

if ((REBOOT)); then
  echo "Reinicie. Na tela azul MOK Manager: Enroll MOK > Continue > Yes > senha > Reboot."
fi
echo "Concluído. Após reiniciar, confira com: nvidia-smi"
read -rp "Reiniciar agora? [s/N] " r
if [[ $r =~ ^[sS]$ ]]; then systemctl reboot; fi
