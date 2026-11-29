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

info() { printf '%s==>%s %s\n' "$C$B" "$N" "$*" >&2; }
ok()   { printf '%s ✔%s %s\n' "$G" "$N" "$*" >&2; }
warn() { printf '%s !%s %s\n' "$Y" "$N" "$*" >&2; }
die()  { printf '%s ✘ %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

# Limpa a tela e mostra o título da seção. Cada seção aparece sozinha.
section() {
    [[ -t 2 ]] && clear 2>/dev/null || true
    printf '%s%s━━━ %s ━━━%s\n\n' "$B" "$C" "$1" "$N" >&2
}

# ----- Menu (somente seleção numérica) --------------------------------------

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

# ----- Sim/Não (somente digitação: s ou n) ----------------------------------

# ask_yn "Pergunta" "s|n" -> retorno 0 para sim, 1 para não
ask_yn() {
    local q="$1" d="$2" r hint
    [[ $d == s ]] && hint="S/n" || hint="s/N"
    while true; do
        read -r -p "$q [$hint]: " r
        r=${r:-$d}
        case $r in
            s|S) return 0 ;;
            n|N) return 1 ;;
            *)   warn "Digite apenas s ou n." ;;
        esac
    done
}

# ----- Entrada digitada -----------------------------------------------------

# Nome completo (descrição do usuário), ex.: "RENAN LOPES".
ask_fullname() {
    local v pat='^[^"\\$]+$'
    while true; do
        read -r -p "Nome completo do usuário (ex.: RENAN LOPES): " v
        v=$(printf '%s' "$v" | sed -E 's/^ +| +$//g')
        if [[ -z $v ]]; then
            warn "Nome obrigatório."
        elif [[ ! $v =~ $pat ]]; then
            warn "Não use aspas, barra invertida ou cifrão."
        else
            echo "$v"; return
        fi
    done
}

# Login derivado do nome completo: minúsculo, sem acentos, sem espaços.
#   "RENAN" -> "renan"   "RENAN LOPES" -> "renanlopes"
derive_username() {
    local t u
    t=$(printf '%s' "$1" | sed \
        -e 's/á/a/g' \
        -e 's/à/a/g' \
        -e 's/â/a/g' \
        -e 's/ã/a/g' \
        -e 's/ä/a/g' \
        -e 's/Á/a/g' \
        -e 's/À/a/g' \
        -e 's/Â/a/g' \
        -e 's/Ã/a/g' \
        -e 's/Ä/a/g' \
        -e 's/é/e/g' \
        -e 's/è/e/g' \
        -e 's/ê/e/g' \
        -e 's/ë/e/g' \
        -e 's/É/e/g' \
        -e 's/È/e/g' \
        -e 's/Ê/e/g' \
        -e 's/Ë/e/g' \
        -e 's/í/i/g' \
        -e 's/ì/i/g' \
        -e 's/î/i/g' \
        -e 's/ï/i/g' \
        -e 's/Í/i/g' \
        -e 's/Ì/i/g' \
        -e 's/Î/i/g' \
        -e 's/Ï/i/g' \
        -e 's/ó/o/g' \
        -e 's/ò/o/g' \
        -e 's/ô/o/g' \
        -e 's/õ/o/g' \
        -e 's/ö/o/g' \
        -e 's/Ó/o/g' \
        -e 's/Ò/o/g' \
        -e 's/Ô/o/g' \
        -e 's/Õ/o/g' \
        -e 's/Ö/o/g' \
        -e 's/ú/u/g' \
        -e 's/ù/u/g' \
        -e 's/û/u/g' \
        -e 's/ü/u/g' \
        -e 's/Ú/u/g' \
        -e 's/Ù/u/g' \
        -e 's/Û/u/g' \
        -e 's/Ü/u/g' \
        -e 's/ç/c/g' \
        -e 's/Ç/c/g' \
        -e 's/ñ/n/g' \
        -e 's/Ñ/n/g')
    u=$(printf '%s' "${t,,}" | tr -cd 'a-z0-9')
    echo "$u"
}

ask_hostname() {
    local v
    while true; do
        read -r -p "Hostname [nixos]: " v
        v=${v:-nixos}
        if [[ $v =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; then
            echo "$v"; return
        fi
        warn "Use minúsculas, números e '-' (até 63 caracteres, sem começar ou terminar com '-')."
    done
}

# Pacotes extras: nomes separados por espaço. Enter = nenhum.
ask_packages() {
    local v p ok
    while true; do
        read -r -p "Pacotes extras do nixpkgs (separados por espaço, Enter = nenhum): " v
        ok=true
        for p in $v; do
            if ! [[ $p =~ ^[A-Za-z0-9_+.-]+$ ]]; then
                warn "Nome inválido: $p"; ok=false; break
            fi
        done
        if $ok; then echo "$v"; return; fi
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

# Gera hash SHA-512 sem expor a senha na linha de comando.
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

info "Verificando conexão com a internet..."
if ! curl -fsS --max-time 10 -o /dev/null https://cache.nixos.org/nix-cache-info; then
    die "Sem internet. Conecte-se (nmtui / nmcli / wpa_supplicant) e rode o script de novo."
fi
ok "Internet OK (modo de boot: ${BOOT_MODE^^})"
sleep 1

# ----- 1. Sistema -----------------------------------------------------------
section "1/5  Sistema"

HOST_NAME=$(ask_hostname)

TZ_OPTS=("America/Sao_Paulo" "America/New_York")
TZ_NAME=${TZ_OPTS[$(( $(menu "Fuso horário:" "${TZ_OPTS[@]}") - 1 ))]}

# Idioma e teclado andam juntos: cada opção define locale + teclado do console + teclado gráfico.
LANG_LABELS=("English (US)  - en_US.UTF-8 / teclado us" "Português (BR) - pt_BR.UTF-8 / teclado br-abnt2")
LANG_LOCALE=(en_US.UTF-8 pt_BR.UTF-8)
LANG_KEYMAP=(us br-abnt2)
LANG_XKB=(us br)
LANG_IDX=$(( $(menu "Idioma e teclado:" "${LANG_LABELS[@]}") - 1 ))
LOCALE=${LANG_LOCALE[$LANG_IDX]}
KEYMAP=${LANG_KEYMAP[$LANG_IDX]}
XKB=${LANG_XKB[$LANG_IDX]}

# ----- 2. Usuário -----------------------------------------------------------
section "2/5  Usuário"

while true; do
    USER_DESC=$(ask_fullname)
    USERNAME=$(derive_username "$USER_DESC")
    if [[ -z $USERNAME || ! $USERNAME =~ ^[a-z_][a-z0-9_-]*$ || $USERNAME == root ]]; then
        warn "Não foi possível gerar um login válido a partir de '$USER_DESC'. Tente outro nome."
        continue
    fi
    info "Login do sistema: ${B}$USERNAME${N}"
    break
done

# A mesma senha é usada para o usuário e para o root.
PASSWORD=$(ask_secret "Senha (usuário e root)")

# ----- 3. Ambiente e pacotes ------------------------------------------------
section "3/5  Ambiente gráfico e pacotes"

DE_NAMES=("Nenhum (somente terminal)" "GNOME" "KDE Plasma 6" "COSMIC")
DE_IDX=$(( $(menu "Ambiente gráfico:" "${DE_NAMES[@]}") - 1 ))

EXTRA_PKGS=$(ask_packages)

# ----- 4. Disco -------------------------------------------------------------
section "4/5  Disco"

mapfile -t DISK_NAMES < <(lsblk -dpno NAME | grep -Ev 'loop|sr[0-9]|rom|zram|ram[0-9]' || true)
(( ${#DISK_NAMES[@]} > 0 )) || die "Nenhum disco utilizável encontrado."

DISK_LABELS=()
for d in "${DISK_NAMES[@]}"; do
    DISK_LABELS+=("$(lsblk -dno NAME,SIZE,MODEL "$d" | awk '{$1=$1; print}')")
done
DISK_IDX=$(( $(menu "Disco de instalação (SERÁ APAGADO):" "${DISK_LABELS[@]}") - 1 ))
DISK=${DISK_NAMES[$DISK_IDX]}

info "Sistema de arquivos da raiz: btrfs (subvolumes @ e @home, compressão zstd)"

# ----- 5. Resumo e instalação ----------------------------------------------
section "5/5  Resumo"

printf '  %-18s %s (%s)\n' "Disco" "$DISK" "$BOOT_MODE" >&2
printf '  %-18s %s\n'      "Sistema de arq." "btrfs" >&2
printf '  %-18s %s\n'      "Hostname" "$HOST_NAME" >&2
printf '  %-18s %s\n'      "Usuário" "$USERNAME ($USER_DESC), sudo" >&2
printf '  %-18s %s\n'      "Fuso horário" "$TZ_NAME" >&2
printf '  %-18s %s\n'      "Locale" "$LOCALE" >&2
printf '  %-18s %s / %s\n' "Teclado" "$KEYMAP" "$XKB" >&2
printf '  %-18s %s\n'      "Ambiente gráfico" "${DE_NAMES[$DE_IDX]}" >&2
printf '  %-18s %s\n'      "Unfree" "sim" >&2
printf '  %-18s %s\n'      "Pacotes extras" "${EXTRA_PKGS:-(nenhum)}" >&2
echo >&2

ask_yn "Confirma a instalação? TODOS OS DADOS DE $DISK SERÃO PERDIDOS." n || die "Cancelado."

# Confirmação extra, digitada, contra cliques acidentais.
read -r -p "Digite APAGAR para confirmar: " typed
[[ $typed == APAGAR ]] || die "Cancelado."

info "Limpando $DISK..."
swapoff -a 2>/dev/null || true
umount -R /mnt 2>/dev/null || true
wipefs -af "$DISK" >/dev/null

# ESP de 1 GiB: começa em 1MiB e termina em 1025MiB (= 1024 MiB de espaço).
if [[ $BOOT_MODE == uefi ]]; then
    info "Criando partições GPT (EFI 1 GiB + raiz)..."
    parted -s "$DISK" -- mklabel gpt \
        mkpart ESP fat32 1MiB 1025MiB \
        set 1 esp on \
        mkpart root 1025MiB 100%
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

info "Formatando a raiz (btrfs)..."
mkfs.btrfs -f -L nixos "$ROOT_PART" >/dev/null
mount "$ROOT_PART" /mnt
btrfs subvolume create /mnt/@ >/dev/null
btrfs subvolume create /mnt/@home >/dev/null
umount /mnt
BTRFS_OPTS="compress=zstd,noatime"
mount -o "subvol=@,$BTRFS_OPTS" "$ROOT_PART" /mnt
mkdir -p /mnt/home
mount -o "subvol=@home,$BTRFS_OPTS" "$ROOT_PART" /mnt/home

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

# Senha em arquivo separado, fora da /nix/store. Mesma senha para usuário e root.
mkdir -p /mnt/etc/nixos/passwords
chmod 700 /mnt/etc/nixos/passwords
HASH=$(hash_pw "$PASSWORD")
printf '%s\n' "$HASH" > "/mnt/etc/nixos/passwords/$USERNAME"
printf '%s\n' "$HASH" > /mnt/etc/nixos/passwords/root
chmod 600 /mnt/etc/nixos/passwords/*
unset PASSWORD HASH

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
        DE_NIX="  services.displayManager.cosmic-greeter.enable = true;
  services.desktopManager.cosmic.enable = true;" ;;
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
  nixpkgs.config.allowUnfree = true;

  # Memória
  zramSwap.enable = true;

  # Ambiente gráfico
$DE_NIX

  # Usuários
  users.users.root.hashedPasswordFile = "/etc/nixos/passwords/root";
  users.users.$USERNAME = {
    isNormalUser = true;
    description = "$USER_DESC";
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

if ask_yn "Reiniciar agora?" s; then
    umount -R /mnt 2>/dev/null || true
    reboot
else
    info "Quando quiser: umount -R /mnt && reboot"
fi
