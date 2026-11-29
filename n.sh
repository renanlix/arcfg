#!/usr/bin/env bash
# =============================================================================
#  nixos-installer: instalador CLI do NixOS (inspirado no archinstall)
#
#  Execute no ISO "Minimal" do NixOS, como root:
#    curl -fsSL https://raw.githubusercontent.com/SEU_USUARIO/SEU_REPO/main/install.sh -o install.sh
#    bash install.sh
# =============================================================================
set -Eeuo pipefail

# Quando executado via pipe, o stdin é o próprio script: reconecta ao terminal.
if [[ ! -t 0 ]]; then
    exec </dev/tty
fi

# ----- Cores e saída --------------------------------------------------------
B=$'\e[1m'; DIM=$'\e[2m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; C=$'\e[36m'; N=$'\e[0m'

info()    { printf '%s==>%s %s\n' "$C$B" "$N" "$*" >&2; }
ok()      { printf '%s ✔%s %s\n' "$G" "$N" "$*" >&2; }
warn()    { printf '%s !%s %s\n' "$Y" "$N" "$*" >&2; }
die()     { printf '%s ✘ %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

section() {
    printf '\n%s%s━━━ %s ━━━%s\n\n' "$B" "$C" "$1" "$N" >&2
}

# ----- Menus (somente seleção numérica) -------------------------------------

# menu "Título" "Opção 1" "Opção 2" ...
# Imprime em stdout o NÚMERO da opção escolhida (1-based).
menu() {
    local title="$1"; shift
    local n=$# i sel
    printf '%s%s%s\n' "$B" "$title" "$N" >&2
    for ((i = 1; i <= n; i++)); do
        printf '  %2d) %s\n' "$i" "${!i}" >&2
    done
    while true; do
        read -r -p "  Escolha [1]: " sel
        sel=${sel:-1}
        if [[ $sel =~ ^[0-9]+$ ]] && (( sel >= 1 && sel <= n )); then
            echo "$sel"; return
        fi
        warn "Opção inválida."
    done
}

# menu_multi "Título" "padrão" "Opção 1" ...
# Imprime em stdout os números escolhidos separados por espaço (vazio = nenhum).
menu_multi() {
    local title="$1" def="$2"; shift 2
    local n=$# i sel x ok
    printf '%s%s%s\n' "$B" "$title" "$N" >&2
    for ((i = 1; i <= n; i++)); do
        printf '  %2d) %s\n' "$i" "${!i}" >&2
    done
    printf '  %sDigite números separados por espaço. Enter = padrão (%s). 0 = nenhum.%s\n' "$DIM" "$def" "$N" >&2
    while true; do
        read -r -p "  Seleção: " sel
        sel=${sel:-$def}
        if [[ $sel == 0 ]]; then echo ""; return; fi
        ok=true
        for x in $sel; do
            if ! [[ $x =~ ^[0-9]+$ ]] || (( x < 1 || x > n )); then ok=false; fi
        done
        if $ok; then echo "$sel"; return; fi
        warn "Seleção inválida."
    done
}

# ----- Entrada digitada (apenas usuário e senhas) ---------------------------

ask_username() {
    local v
    while true; do
        read -r -p "Nome do usuário: " v
        if [[ $v =~ ^[a-z_][a-z0-9_-]*$ && $v != root ]]; then
            echo "$v"; return
        fi
        warn "Use minúsculas, números, '_' ou '-', começando com letra ou '_'. Não use 'root'."
    done
}

ask_secret() {
    local p1 p2
    while true; do
        read -r -s -p "$1: " p1; echo >&2
        read -r -s -p "Confirme: " p2; echo >&2
        if [[ -z $p1 ]]; then
            warn "Senha vazia."
        elif [[ $p1 != "$p2" ]]; then
            warn "As senhas não conferem."
        else
            printf '%s' "$p1"; return
        fi
    done
}

# Gera hash SHA-512 (crypt) sem expor a senha na linha de comando.
hash_pw() {
    if command -v openssl >/dev/null 2>&1; then
        printf '%s' "$1" | openssl passwd -6 -stdin
    else
        PW="$1" nix-shell -p openssl --run 'printf "%s" "$PW" | openssl passwd -6 -stdin'
    fi
}

# Nome da partição (sda1 / nvme0n1p1 / mmcblk0p1)
part() {
    if [[ $DISK =~ [0-9]$ ]]; then echo "${DISK}p$1"; else echo "${DISK}$1"; fi
}

# ----- 0. Verificações iniciais ---------------------------------------------
[[ $EUID -eq 0 ]] || die "Execute como root (use sudo)."
command -v nixos-install >/dev/null || die "nixos-install não encontrado. Use o ISO do NixOS."

if [[ -d /sys/firmware/efi ]]; then BOOT_MODE=uefi; else BOOT_MODE=bios; fi

printf '\n%s NixOS CLI Installer %s\n' "$B" "$N" >&2
printf '  Modo de boot: %s%s%s\n' "$B" "${BOOT_MODE^^}" "$N" >&2

info "Verificando conexão com a internet..."
if ! curl -fsS --max-time 10 -o /dev/null https://cache.nixos.org/nix-cache-info; then
    die "Sem internet. Conecte-se (nmtui / nmcli / wpa_supplicant) e rode o script de novo."
fi
ok "Internet OK"

# ----- 1. Sistema -----------------------------------------------------------
section "1/6  Sistema"

HOSTNAME_OPTS=(nixos nixos-desktop nixos-laptop nixos-server)
HOST_NAME=${HOSTNAME_OPTS[$(( $(menu "Hostname:" "${HOSTNAME_OPTS[@]}") - 1 ))]}

TZ_OPTS=(
    "America/Fortaleza"
    "America/Sao_Paulo"
    "America/New_York"
    "America/Los_Angeles"
    "Europe/Lisbon"
    "Europe/London"
    "Europe/Berlin"
    "UTC"
)
TZ_NAME=${TZ_OPTS[$(( $(menu "Fuso horário:" "${TZ_OPTS[@]}") - 1 ))]}

# Idioma e teclado andam juntos: cada opção define locale + layout do console + layout gráfico.
LANG_LABELS=("English (US)  - en_US.UTF-8 / keymap us" "Português (BR) - pt_BR.UTF-8 / keymap br-abnt2")
LANG_LOCALE=(en_US.UTF-8 pt_BR.UTF-8)
LANG_KEYMAP=(us br-abnt2)
LANG_XKB=(us br)
LANG_IDX=$(( $(menu "Idioma e teclado:" "${LANG_LABELS[@]}") - 1 ))
LOCALE=${LANG_LOCALE[$LANG_IDX]}
KEYMAP=${LANG_KEYMAP[$LANG_IDX]}
XKB=${LANG_XKB[$LANG_IDX]}

# ----- 2. Usuários e acesso -------------------------------------------------
section "2/6  Usuários e acesso"

USERNAME=$(ask_username)
USER_PASS=$(ask_secret "Senha do usuário $USERNAME")

ROOT_MODE=$(menu "Senha do root:" "Igual à do usuário" "Definir senha separada")
if [[ $ROOT_MODE == 1 ]]; then
    ROOT_PASS=$USER_PASS
else
    ROOT_PASS=$(ask_secret "Senha do root")
fi

SSH_ON=$(( $(menu "Servidor SSH:" "Desativado" "Ativado") - 1 ))
UNFREE=$(( $(menu "Pacotes proprietários (unfree: NVIDIA, Steam, codecs):" "Não" "Sim") - 1 ))

# ----- 3. Ambiente e pacotes ------------------------------------------------
section "3/6  Ambiente gráfico e pacotes"

DE_OPTS=("Nenhum (somente terminal)" "GNOME" "KDE Plasma 6" "XFCE")
DE_IDX=$(( $(menu "Ambiente gráfico:" "${DE_OPTS[@]}") - 1 ))

PKG_OPTS=(git vim neovim htop wget curl tmux firefox ripgrep fastfetch unzip)
PKG_SEL=$(menu_multi "Pacotes extras:" "1 2 4 5 6" "${PKG_OPTS[@]}")
EXTRA_PKGS=""
for i in $PKG_SEL; do EXTRA_PKGS+=" ${PKG_OPTS[$((i - 1))]}"; done
EXTRA_PKGS=${EXTRA_PKGS# }

# ----- 4. Disco -------------------------------------------------------------
section "4/6  Disco"

mapfile -t DISK_NAMES < <(lsblk -dpno NAME | grep -Ev 'loop|sr[0-9]|rom|zram|ram[0-9]' || true)
(( ${#DISK_NAMES[@]} > 0 )) || die "Nenhum disco utilizável encontrado."

DISK_LABELS=()
for d in "${DISK_NAMES[@]}"; do
    DISK_LABELS+=("$(lsblk -dno NAME,SIZE,MODEL "$d" | awk '{$1=$1; print}')")
done
DISK_IDX=$(( $(menu "Disco de instalação (SERÁ APAGADO):" "${DISK_LABELS[@]}") - 1 ))
DISK=${DISK_NAMES[$DISK_IDX]}

FS_OPTS=("ext4" "btrfs (subvolumes @ e @home, compressão zstd)")
FS_IDX=$(( $(menu "Sistema de arquivos da raiz:" "${FS_OPTS[@]}") - 1 ))
FS=$([[ $FS_IDX == 1 ]] && echo btrfs || echo ext4)

# ----- 5. Resumo ------------------------------------------------------------
section "5/6  Resumo"

DE_NAMES=("Nenhum" "GNOME" "KDE Plasma 6" "XFCE")
printf '  %-18s %s (%s)\n' "Disco" "$DISK" "$BOOT_MODE" >&2
printf '  %-18s %s\n'      "Sistema de arq." "$FS" >&2
printf '  %-18s %s\n'      "Hostname" "$HOST_NAME" >&2
printf '  %-18s %s\n'      "Usuário" "$USERNAME (sudo)" >&2
printf '  %-18s %s\n'      "Fuso horário" "$TZ_NAME" >&2
printf '  %-18s %s\n'      "Locale" "$LOCALE" >&2
printf '  %-18s %s / %s\n' "Teclado" "$KEYMAP" "$XKB" >&2
printf '  %-18s %s\n'      "Ambiente gráfico" "${DE_NAMES[$DE_IDX]}" >&2
printf '  %-18s %s\n'      "SSH" "$([[ $SSH_ON == 1 ]] && echo sim || echo não)" >&2
printf '  %-18s %s\n'      "Unfree" "$([[ $UNFREE == 1 ]] && echo sim || echo não)" >&2
printf '  %-18s %s\n'      "Pacotes extras" "${EXTRA_PKGS:-(nenhum)}" >&2
echo >&2

CONFIRM=$(menu "Confirma a instalação? TODOS OS DADOS DE $DISK SERÃO PERDIDOS." "Cancelar" "Instalar")
[[ $CONFIRM == 2 ]] || die "Cancelado."

# Confirmação extra, digitada, por segurança contra cliques acidentais.
read -r -p "Digite APAGAR para confirmar: " typed
[[ $typed == APAGAR ]] || die "Cancelado."

# ----- 6. Instalação --------------------------------------------------------
section "6/6  Instalação"

info "Limpando $DISK..."
swapoff -a 2>/dev/null || true
umount -R /mnt 2>/dev/null || true
wipefs -af "$DISK" >/dev/null

if [[ $BOOT_MODE == uefi ]]; then
    info "Criando partições GPT (EFI 512M + raiz)..."
    parted -s "$DISK" -- mklabel gpt \
        mkpart ESP fat32 1MiB 513MiB \
        set 1 esp on \
        mkpart root 513MiB 100%
else
    info "Criando partição MBR (raiz)..."
    parted -s "$DISK" -- mklabel msdos \
        mkpart primary 1MiB 100% \
        set 1 boot on
fi
udevadm settle
sleep 1

if [[ $BOOT_MODE == uefi ]]; then
    BOOT_PART=$(part 1)
    ROOT_PART=$(part 2)
    mkfs.fat -F32 -n BOOT "$BOOT_PART" >/dev/null
else
    ROOT_PART=$(part 1)
fi

info "Formatando a raiz ($FS)..."
if [[ $FS == btrfs ]]; then
    mkfs.btrfs -f -L nixos "$ROOT_PART" >/dev/null
    mount "$ROOT_PART" /mnt
    btrfs subvolume create /mnt/@ >/dev/null
    btrfs subvolume create /mnt/@home >/dev/null
    umount /mnt
    BTRFS_OPTS="compress=zstd,noatime"
    mount -o "subvol=@,$BTRFS_OPTS" "$ROOT_PART" /mnt
    mkdir -p /mnt/home
    mount -o "subvol=@home,$BTRFS_OPTS" "$ROOT_PART" /mnt/home
else
    mkfs.ext4 -F -L nixos "$ROOT_PART" >/dev/null
    mount "$ROOT_PART" /mnt
fi

if [[ $BOOT_MODE == uefi ]]; then
    mkdir -p /mnt/boot
    mount "$BOOT_PART" /mnt/boot
fi
ok "Partições montadas em /mnt"

info "Gerando hardware-configuration.nix..."
nixos-generate-config --root /mnt >/dev/null

# stateVersion precisa ser "YY.MM" (ex.: 26.11), sem sufixo beta/commit.
NIX_VER=$(nixos-version | grep -oE '^[0-9]+\.[0-9]+' | head -n1)
[[ -n $NIX_VER ]] || die "Não foi possível determinar a versão do NixOS."

# Senhas em arquivos separados, fora da /nix/store.
mkdir -p /mnt/etc/nixos/passwords
chmod 700 /mnt/etc/nixos/passwords
hash_pw "$USER_PASS" > "/mnt/etc/nixos/passwords/$USERNAME"
hash_pw "$ROOT_PASS" > /mnt/etc/nixos/passwords/root
chmod 600 /mnt/etc/nixos/passwords/*
unset USER_PASS ROOT_PASS

# Bootloader
if [[ $BOOT_MODE == uefi ]]; then
    BOOT_NIX="  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;"
else
    BOOT_NIX="  boot.loader.grub.enable = true;
  boot.loader.grub.device = \"$DISK\";"
fi

# Ambiente gráfico
case $DE_IDX in
    1)
        DE_NIX="  services.xserver.enable = true;
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;" ;;
    2)
        DE_NIX="  services.displayManager.sddm.enable = true;
  services.desktopManager.plasma6.enable = true;" ;;
    3)
        DE_NIX="  services.xserver.enable = true;
  services.xserver.desktopManager.xfce.enable = true;
  services.displayManager.lightdm.enable = true;" ;;
    *)
        DE_NIX="" ;;
esac
if [[ -n $DE_NIX ]]; then
    DE_NIX+="
  services.xserver.xkb.layout = \"$XKB\";
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
  };
  security.rtkit.enable = true;"
fi

SSH_NIX=""
[[ $SSH_ON == 1 ]] && SSH_NIX="  services.openssh.enable = true;"

UNFREE_NIX=$([[ $UNFREE == 1 ]] && echo true || echo false)
PKGS="git wget curl htop $EXTRA_PKGS"

cat > /mnt/etc/nixos/configuration.nix <<EOF
# Gerado pelo nixos-installer em $(date -Iseconds)
{ config, pkgs, ... }:

{
  imports = [ ./hardware-configuration.nix ];

$BOOT_NIX

  # Rede e host
  networking.hostName = "$HOST_NAME";
  networking.networkmanager.enable = true;

  # Localização
  time.timeZone = "$TZ_NAME";
  i18n.defaultLocale = "$LOCALE";
  console.keyMap = "$KEYMAP";

  # Nix
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
  nixpkgs.config.allowUnfree = $UNFREE_NIX;

  # Memória
  zramSwap.enable = true;

  # Ambiente gráfico
$DE_NIX

  # Serviços
$SSH_NIX

  # Usuários
  users.users.root.hashedPasswordFile = "/etc/nixos/passwords/root";
  users.users.$USERNAME = {
    isNormalUser = true;
    description = "$USERNAME";
    extraGroups = [ "wheel" "networkmanager" ];
    hashedPasswordFile = "/etc/nixos/passwords/$USERNAME";
  };

  environment.systemPackages = with pkgs; [ $PKGS ];

  system.stateVersion = "$NIX_VER";
}
EOF
ok "configuration.nix criado em /mnt/etc/nixos"

info "Validando sintaxe..."
nix-instantiate --parse /mnt/etc/nixos/configuration.nix >/dev/null \
    || die "configuration.nix com erro de sintaxe. Veja /mnt/etc/nixos/configuration.nix."

info "Instalando NixOS (pode demorar bastante)..."
nixos-install --root /mnt --no-root-passwd

ok "NixOS instalado com sucesso!"
echo >&2

if [[ $(menu "Reiniciar agora?" "Não" "Sim") == 2 ]]; then
    umount -R /mnt 2>/dev/null || true
    reboot
else
    info "Quando quiser: umount -R /mnt && reboot"
fi
