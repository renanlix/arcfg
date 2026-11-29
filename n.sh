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
B=$'\e[1m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; C=$'\e[36m'; N=$'\e[0m'

info() { printf '%s==>%s %s\n' "$C$B" "$N" "$*" >&2; }
ok()   { printf '%s ✔%s %s\n' "$G" "$N" "$*" >&2; }
warn() { printf '%s !%s %s\n' "$Y" "$N" "$*" >&2; }
die()  { printf '%s ✘ %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

# Limpa a tela (sequências ANSI direto no stderr, para não contaminar $(...)).
# Chamada antes de CADA pergunta, para que ela apareça sozinha na tela.
clear_screen() {
    [[ -t 2 ]] && printf '\e[H\e[2J\e[3J' >&2 || true
}

# ----- Menu (somente seleção numérica) --------------------------------------

# menu "Pergunta" "Opção 1" "Opção 2" ...
# Imprime em stdout o NÚMERO da opção escolhida (1-based).
menu() {
    local title="$1"; shift
    local n=$# i sel
    clear_screen
    printf '%s%s%s\n\n' "$B" "$title" "$N" >&2
    for ((i = 1; i <= n; i++)); do
        printf '  %2d) %s\n' "$i" "${!i}" >&2
    done
    while true; do
        read -r -p $'\n  Escolha [1]: ' sel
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
    clear_screen
    printf '%s%s%s\n\n' "$B" "$q" "$N" >&2
    while true; do
        read -r -p "  [$hint]: " r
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
    clear_screen
    printf '%sNome completo do usuário%s\n\n' "$B" "$N" >&2
    while true; do
        read -r -p "  (ex.: RENAN LOPES): " v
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
    # Remove acentos por substituição literal do bash (independe do locale)
    # e mantém só a-z e 0-9 em minúsculas.
    local t="$1" u
    t=${t//á/a}
    t=${t//à/a}
    t=${t//â/a}
    t=${t//ã/a}
    t=${t//ä/a}
    t=${t//Á/a}
    t=${t//À/a}
    t=${t//Â/a}
    t=${t//Ã/a}
    t=${t//Ä/a}
    t=${t//é/e}
    t=${t//è/e}
    t=${t//ê/e}
    t=${t//ë/e}
    t=${t//É/e}
    t=${t//È/e}
    t=${t//Ê/e}
    t=${t//Ë/e}
    t=${t//í/i}
    t=${t//ì/i}
    t=${t//î/i}
    t=${t//ï/i}
    t=${t//Í/i}
    t=${t//Ì/i}
    t=${t//Î/i}
    t=${t//Ï/i}
    t=${t//ó/o}
    t=${t//ò/o}
    t=${t//ô/o}
    t=${t//õ/o}
    t=${t//ö/o}
    t=${t//Ó/o}
    t=${t//Ò/o}
    t=${t//Ô/o}
    t=${t//Õ/o}
    t=${t//Ö/o}
    t=${t//ú/u}
    t=${t//ù/u}
    t=${t//û/u}
    t=${t//ü/u}
    t=${t//Ú/u}
    t=${t//Ù/u}
    t=${t//Û/u}
    t=${t//Ü/u}
    t=${t//ç/c}
    t=${t//Ç/c}
    t=${t//ñ/n}
    t=${t//Ñ/n}
    u=$(printf '%s' "${t,,}" | tr -cd 'a-z0-9')
    echo "$u"
}

ask_hostname() {
    local v
    clear_screen
    printf '%sHostname%s\n\n' "$B" "$N" >&2
    while true; do
        read -r -p "  [nixos]: " v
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
    clear_screen
    printf '%sPacotes extras do nixpkgs%s\n' "$B" "$N" >&2
    printf '  Separados por espaço. Enter = nenhum.\n\n' >&2
    while true; do
        read -r -p "  Pacotes: " v
        ok=true
        for p in $v; do
            if ! [[ $p =~ ^[A-Za-z0-9_+.-]+$ ]]; then
                warn "Nome inválido: $p"; ok=false; break
            fi
        done
        if $ok; then echo "$v"; return; fi
    done
}

# Senha digitada duas vezes, sem eco.
ask_secret() {
    local p1 p2
    clear_screen
    printf '%s%s%s\n\n' "$B" "$1" "$N" >&2
    while true; do
        read -r -s -p "  Senha: " p1; echo >&2
        read -r -s -p "  Confirme: " p2; echo >&2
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

# Detecta GPU NVIDIA via sysfs (vendor 0x10de, classe de vídeo 0x03xxxx).
has_nvidia_gpu() {
    local d
    for d in /sys/bus/pci/devices/*; do
        [[ -r $d/vendor && -r $d/class ]] || continue
        if [[ $(cat "$d/vendor") == 0x10de && $(cat "$d/class") == 0x03* ]]; then
            return 0
        fi
    done
    return 1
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

NVIDIA=0
if has_nvidia_gpu; then
    NVIDIA=1
    ok "Placa NVIDIA detectada: o driver proprietário será instalado."
fi
sleep 1

# ----- Perguntas (cada uma aparece sozinha na tela) -------------------------

HOST_NAME=$(ask_hostname)

TZ_OPTS=("America/Sao_Paulo" "America/New_York")
TZ_NAME=${TZ_OPTS[$(( $(menu "Fuso horário" "${TZ_OPTS[@]}") - 1 ))]}

LANG_LABELS=("English (US)  - en_US.UTF-8 / teclado us" "Português (BR) - pt_BR.UTF-8 / teclado br-abnt2")
LANG_LOCALE=(en_US.UTF-8 pt_BR.UTF-8)
LANG_KEYMAP=(us br-abnt2)
LANG_XKB=(us br)
LANG_IDX=$(( $(menu "Idioma e teclado" "${LANG_LABELS[@]}") - 1 ))
LOCALE=${LANG_LOCALE[$LANG_IDX]}
KEYMAP=${LANG_KEYMAP[$LANG_IDX]}
XKB=${LANG_XKB[$LANG_IDX]}

while true; do
    USER_DESC=$(ask_fullname)
    USERNAME=$(derive_username "$USER_DESC")
    if [[ -z $USERNAME || ! $USERNAME =~ ^[a-z_][a-z0-9_-]*$ || $USERNAME == root ]]; then
        clear_screen
        warn "Não foi possível gerar um login válido a partir de '$USER_DESC'. Tente outro nome."
        sleep 2
        continue
    fi
    break
done

# A mesma senha é usada para o usuário e para o root.
PASSWORD=$(ask_secret "Senha para o usuário $USERNAME (também usada pelo root)")

DE_NAMES=("Nenhum (somente terminal)" "GNOME" "KDE Plasma 6" "COSMIC")
DE_IDX=$(( $(menu "Ambiente gráfico" "${DE_NAMES[@]}") - 1 ))

EXTRA_PKGS=$(ask_packages)

mapfile -t DISK_NAMES < <(lsblk -dpno NAME | grep -Ev 'loop|sr[0-9]|rom|zram|ram[0-9]' || true)
(( ${#DISK_NAMES[@]} > 0 )) || die "Nenhum disco utilizável encontrado."

DISK_LABELS=()
for d in "${DISK_NAMES[@]}"; do
    DISK_LABELS+=("$(lsblk -dno NAME,SIZE,MODEL "$d" | awk '{$1=$1; print}')")
done
DISK_IDX=$(( $(menu "Disco de instalação (SERÁ APAGADO)" "${DISK_LABELS[@]}") - 1 ))
DISK=${DISK_NAMES[$DISK_IDX]}

# Resumo: a própria tela de confirmação.
clear_screen
printf '%sResumo da instalação%s\n\n' "$B" "$N" >&2
printf '  %-20s %s (%s)\n' "Disco" "$DISK" "$BOOT_MODE" >&2
printf '  %-20s %s\n'      "Sistema de arq." "btrfs (@ e @home, zstd)" >&2
printf '  %-20s %s\n'      "Hostname" "$HOST_NAME" >&2
printf '  %-20s %s\n'      "Usuário" "$USERNAME ($USER_DESC), sudo" >&2
printf '  %-20s %s\n'      "Fuso horário" "$TZ_NAME" >&2
printf '  %-20s %s / %s\n' "Teclado" "$KEYMAP" "$XKB" >&2
printf '  %-20s %s\n'      "Ambiente gráfico" "${DE_NAMES[$DE_IDX]}" >&2
printf '  %-20s %s\n'      "Driver NVIDIA" "$([[ $NVIDIA == 1 ]] && echo sim || echo não)" >&2
printf '  %-20s %s\n'      "Unfree" "sim" >&2
printf '  %-20s %s\n'      "Flatpak + Flathub" "sim" >&2
printf '  %-20s %s\n'      "Pacotes extras" "${EXTRA_PKGS:-(nenhum)}" >&2
echo >&2

ask_yn "Confirma a instalação? TODOS OS DADOS DE $DISK SERÃO PERDIDOS." n || die "Cancelado."

clear_screen
printf '%sDigite APAGAR para confirmar%s\n\n' "$B" "$N" >&2
read -r -p "  > " typed
[[ $typed == APAGAR ]] || die "Cancelado."

# ----- Instalação -----------------------------------------------------------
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
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.timeout = 2;"
else
    BOOT_NIX="  boot.loader.grub.enable = true;
  boot.loader.grub.device = \"$DISK\";
  boot.loader.timeout = 2;"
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

# Driver NVIDIA proprietário
NVIDIA_NIX=""
if [[ $NVIDIA == 1 ]]; then
    NVIDIA_NIX="  hardware.graphics.enable = true;
  services.xserver.videoDrivers = [ \"nvidia\" ];
  hardware.nvidia = {
    modesetting.enable = true;
    open = true;
    package = config.boot.kernelPackages.nvidiaPackages.stable;
  };"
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

  # Flatpak + Flathub
  services.flatpak.enable = true;
  systemd.services.flathub-setup = {
    description = "Adiciona o remote Flathub";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    path = [ pkgs.flatpak ];
    script = "flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
  };

  # Driver gráfico NVIDIA (proprietário)
$NVIDIA_NIX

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
