#!/usr/bin/env bash
# =============================================================================
#  nixos-installer - instalador CLI do NixOS (inspirado no archinstall)
#
#  Execute no ISO "Minimal" do NixOS, como root (ou com sudo):
#    curl -fsSL https://raw.githubusercontent.com/SEU_USUARIO/SEU_REPO/main/install.sh | sudo bash
# =============================================================================
set -Eeuo pipefail

# Quando executado via pipe, o stdin é o próprio script: reconecta ao terminal.
if [[ ! -t 0 ]]; then
    exec </dev/tty
fi

# ----- Helpers de saída ------------------------------------------------------
B=$'\e[1m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; C=$'\e[36m'; N=$'\e[0m'
info() { printf '%s==>%s %s\n' "$C$B" "$N" "$*" >&2; }
ok()   { printf '%s ✔%s %s\n' "$G" "$N" "$*" >&2; }
warn() { printf '%s !%s %s\n' "$Y" "$N" "$*" >&2; }
die()  { printf '%s ✘ %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

# ----- Helpers de entrada ----------------------------------------------------
# ask "pergunta" [padrão]  -> imprime a resposta em stdout
ask() {
    local prompt="$1" default="${2:-}" reply
    if [[ -n $default ]]; then
        read -r -p "$prompt [$default]: " reply
        echo "${reply:-$default}"
    else
        read -r -p "$prompt: " reply
        echo "$reply"
    fi
}

# ask_required "pergunta" [padrão] -> repete até ter um valor não vazio
ask_required() {
    local v
    while true; do
        v=$(ask "$@")
        if [[ -n $v ]]; then echo "$v"; return; fi
        warn "Valor obrigatório."
    done
}

# ask_secret "pergunta" -> senha com confirmação, sem eco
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
            echo "$p1"; return
        fi
    done
}

# choose "título" "opção 1" "opção 2" ... -> imprime o texto da opção escolhida
choose() {
    local title="$1"; shift
    local n=$# i sel
    printf '\n%s%s%s\n' "$B" "$title" "$N" >&2
    for ((i = 1; i <= n; i++)); do
        printf '  %d) %s\n' "$i" "${!i}" >&2
    done
    while true; do
        read -r -p "Escolha [1]: " sel
        sel=${sel:-1}
        if [[ $sel =~ ^[0-9]+$ ]] && (( sel >= 1 && sel <= n )); then
            echo "${!sel}"; return
        fi
        warn "Opção inválida."
    done
}

# yesno "pergunta" [y|n] -> retorno 0 para sim
yesno() {
    local q="$1" d="${2:-n}" hint r
    [[ $d == y ]] && hint="S/n" || hint="s/N"
    read -r -p "$q [$hint]: " r
    r=${r:-$d}
    [[ $r =~ ^[sSyY]$ ]]
}

# Monta o nome da partição (sda1 / nvme0n1p1 / mmcblk0p1)
part() {
    if [[ $DISK =~ [0-9]$ ]]; then echo "${DISK}p$1"; else echo "${DISK}$1"; fi
}

# ----- 1. Verificações iniciais ----------------------------------------------
[[ $EUID -eq 0 ]] || die "Execute como root (use sudo)."
command -v nixos-install >/dev/null || die "nixos-install não encontrado. Use o ISO do NixOS."

if [[ -d /sys/firmware/efi ]]; then BOOT_MODE=uefi; else BOOT_MODE=bios; fi

cat >&2 <<EOF

${B}NixOS CLI Installer${N}
Modo de boot detectado: ${B}${BOOT_MODE^^}${N}

EOF

info "Verificando conexão com a internet..."
if ! curl -fsS --max-time 10 -o /dev/null https://cache.nixos.org/nix-cache-info; then
    die "Sem internet. Conecte-se primeiro (use nmtui, nmcli ou wpa_supplicant) e rode o script de novo."
fi
ok "Internet OK"

# ----- 2. Perguntas: sistema -------------------------------------------------
info "Configurações do sistema"
HOST_NAME=$(ask_required "Hostname" "nixos")

while true; do
    USERNAME=$(ask_required "Nome do usuário" "usuario")
    [[ $USERNAME =~ ^[a-z_][a-z0-9_-]*$ ]] && break
    warn "Use apenas letras minúsculas, números, '_' e '-'."
done

USER_PASS=$(ask_secret "Senha do usuário $USERNAME")
if yesno "Usar a mesma senha para o root?" y; then
    ROOT_PASS=$USER_PASS
else
    ROOT_PASS=$(ask_secret "Senha do root")
fi

TZ_NAME=$(ask_required "Fuso horário" "America/Fortaleza")
LOCALE=$(ask_required "Locale" "pt_BR.UTF-8")
KEYMAP=$(ask_required "Layout do teclado no console" "br-abnt2")
XKB=$(ask_required "Layout do teclado gráfico (xkb)" "br")

if yesno "Habilitar servidor SSH?" n; then SSH_ON=true; else SSH_ON=false; fi
if yesno "Permitir pacotes proprietários (unfree: drivers NVIDIA, Steam...)?" y; then
    UNFREE=true
else
    UNFREE=false
fi

# ----- 3. Perguntas: ambiente gráfico e pacotes ------------------------------
DE=$(choose "Ambiente gráfico:" "Nenhum (somente terminal)" "GNOME" "KDE Plasma 6" "XFCE")
EXTRA_PKGS=$(ask "Pacotes extras do nixpkgs (separados por espaço)" "")

# ----- 4. Perguntas: disco ---------------------------------------------------
info "Discos encontrados:"
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL >&2 || true
echo >&2

mapfile -t DISKS < <(lsblk -dpno NAME,SIZE,MODEL | grep -Ev 'loop|sr[0-9]|rom|zram|ram[0-9]' || true)
(( ${#DISKS[@]} > 0 )) || die "Nenhum disco utilizável encontrado."

DISK_LINE=$(choose "Selecione o disco de instalação (SERÁ APAGADO COMPLETAMENTE):" "${DISKS[@]}")
DISK=$(awk '{print $1}' <<<"$DISK_LINE")

FS=$(choose "Sistema de arquivos da raiz:" "ext4" "btrfs (subvolumes @ e @home)")
FS=${FS%% *}

# ----- 5. Resumo e confirmação -----------------------------------------------
cat >&2 <<EOF

${B}Resumo da instalação${N}
  Disco ............ $DISK ($BOOT_MODE)
  Sistema de arq. . $FS  (+ zram swap)
  Hostname ......... $HOST_NAME
  Usuário .......... $USERNAME (sudo)
  Fuso horário ..... $TZ_NAME
  Locale ........... $LOCALE
  Teclado ......... console=$KEYMAP  xkb=$XKB
  Ambiente gráfico . $DE
  SSH .............. $SSH_ON
  Unfree ........... $UNFREE
  Extras ........... ${EXTRA_PKGS:-(nenhum)}

EOF

yesno "Continuar? TODOS OS DADOS DE $DISK SERÃO PERDIDOS." n || die "Cancelado."
read -r -p "Digite APAGAR para confirmar: " confirm
[[ $confirm == APAGAR ]] || die "Cancelado."

# ----- 6. Particionamento ----------------------------------------------------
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

# ----- 7. Geração da configuração --------------------------------------------
info "Gerando hardware-configuration.nix..."
nixos-generate-config --root /mnt >/dev/null
NIX_VER=$(nixos-version | cut -d. -f1,2)

# Senhas ficam em arquivos separados (não vão para a /nix/store).
mkdir -p /mnt/etc/nixos/passwords
chmod 700 /mnt/etc/nixos/passwords
printf '%s\n' "$(printf '%s' "$USER_PASS" | openssl passwd -6 -stdin)" > "/mnt/etc/nixos/passwords/$USERNAME"
printf '%s\n' "$(printf '%s' "$ROOT_PASS" | openssl passwd -6 -stdin)" > /mnt/etc/nixos/passwords/root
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
case $DE in
    GNOME)
        DE_NIX="  services.xserver.enable = true;
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;" ;;
    KDE*)
        DE_NIX="  services.displayManager.sddm.enable = true;
  services.desktopManager.plasma6.enable = true;" ;;
    XFCE)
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
$SSH_ON && SSH_NIX="  services.openssh.enable = true;"

PKGS="git vim wget curl htop $EXTRA_PKGS"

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
  nixpkgs.config.allowUnfree = $UNFREE;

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

# ----- 8. Instalação ---------------------------------------------------------
info "Instalando NixOS (pode demorar bastante)..."
nixos-install --root /mnt --no-root-passwd

ok "NixOS instalado com sucesso!"
echo >&2

if yesno "Reiniciar agora?" y; then
    umount -R /mnt 2>/dev/null || true
    reboot
else
    info "Quando quiser: umount -R /mnt && reboot"
fi
