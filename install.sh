set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-all}"
BACKUP_DIR="$HOME/.setup-backup-$(date +%Y%m%d-%H%M%S)"
SOURCE_HOME="${SOURCE_HOME:-$HOME}"
log()  { printf '\n\033[1;36m==>\033[0m \033[1m%s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[!] %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m[x] %s\033[0m\n' "$*" >&2; exit 1; }

case "$MODE" in
  all|packages|configs) ;;
  *) die "Usage: $0 [all|packages|configs]" ;;
esac

[[ $EUID -eq 0 ]] && die "Do not run as root. Run as your normal user."
command -v pacman >/dev/null 2>&1 || die "This setup targets Arch-based systems (pacman not found)."

read_pkg_list() {grep -vE '^\s*(#|$)' "$1" | sed 's/[[:space:]]*$//'}

CHAOTIC_KEY="3056513887B78AEB"
CHAOTIC_KEYRING_URL="https://cdn-mirror.chaotic.cx/chaotic-aur/chaotic-keyring.pkg.tar.zst"
CHAOTIC_MIRRORLIST_URL="https://cdn-mirror.chaotic.cx/chaotic-aur/chaotic-mirrorlist.pkg.tar.zst"
PACMAN_CONF="/etc/pacman.conf"

setup_chaotic_aur() {
  log "Configuring Chaotic AUR"

  if ! sudo pacman-key --list-keys "$CHAOTIC_KEY" >/dev/null 2>&1; then
    log "Importing Chaotic AUR signing key"
    sudo pacman-key --recv-key "$CHAOTIC_KEY" --keyserver keyserver.ubuntu.com
  fi
  sudo pacman-key --lsign-key "$CHAOTIC_KEY" >/dev/null

  if ! pacman -Qq chaotic-keyring chaotic-mirrorlist >/dev/null 2>&1; then
    log "Installing Chaotic AUR keyring and mirrorlist"
    sudo pacman -U --noconfirm "$CHAOTIC_KEYRING_URL" "$CHAOTIC_MIRRORLIST_URL"
  fi

  if ! grep -q '^\[chaotic-aur\]' "$PACMAN_CONF"; then
    log "Adding [chaotic-aur] to $PACMAN_CONF"
    sudo cp -a "$PACMAN_CONF" "$PACMAN_CONF.bak.$(date +%Y%m%d-%H%M%S)"
    printf '\n[chaotic-aur]\nInclude = /etc/pacman.d/chaotic-mirrorlist\n' | sudo tee -a "$PACMAN_CONF" >/dev/null
  fi

  log "Syncing package databases and upgrading system"
  sudo pacman -Syu --noconfirm
}

install_packages() {
  local -a wanted=() official=() missing_official=() aur_pkgs=() combined_aur=() failed=()
  local pkg
  setup_chaotic_aur
  mapfile -t wanted < <(read_pkg_list "$SCRIPT_DIR/packages/pacman.txt")
  log "Resolving official repo packages (${#wanted[@]} listed)"
  if ((${#wanted[@]})); then
    local -A in_repo=()
    while IFS= read -r pkg; do in_repo["$pkg"]=1; done < <(pacman -Slq)
    for pkg in "${wanted[@]}"; do
      if [[ "$pkg" == "exfat-utils" ]] && pacman -Qq exfatprogs >/dev/null 2>&1; then
        echo "    skipping exfat-utils (exfatprogs already installed)"
        continue
      fi
      if [[ "$pkg" == "rustup" ]] && pacman -Qq rust >/dev/null 2>&1; then
        echo "    skipping rustup (rust already installed; remove rust first if you want rustup)"
        continue
      fi
      if [[ -n "${in_repo[$pkg]:-}" ]]; then
        official+=("$pkg")
      else
        missing_official+=("$pkg")
      fi
    done
  fi

  if ((${#official[@]})); then
    log "Installing ${#official[@]} official repo packages"
    if ! sudo pacman -S --needed --noconfirm "${official[@]}"; then
      warn "Batch pacman install failed; retrying individually to skip unavailable packages"
      for pkg in "${official[@]}"; do
        if ! sudo pacman -S --needed --noconfirm "$pkg"; then
          warn "Failed to install repo package: $pkg"
          failed+=("$pkg")
        fi
      done
    fi
  fi

  if ((${#missing_official[@]})); then
    warn "Not found in configured repos (will try via AUR helper): ${missing_official[*]}"
  fi

  if ! command -v yay >/dev/null 2>&1 && ! command -v paru >/dev/null 2>&1; then
    log "Bootstrapping yay-bin (AUR helper)"
    sudo pacman -S --needed --noconfirm base-devel git
    local tmp
    tmp="$(mktemp -d)"
    git clone https://aur.archlinux.org/yay-bin.git "$tmp/yay-bin"
    (cd "$tmp/yay-bin" && makepkg -si --noconfirm)
    rm -rf "$tmp"
  fi

  local aur_helper=""
  if command -v yay >/dev/null 2>&1; then
    aur_helper="yay"
  elif command -v paru >/dev/null 2>&1; then
    aur_helper="paru"
  fi

  mapfile -t aur_pkgs < <(read_pkg_list "$SCRIPT_DIR/packages/aur.txt")
  combined_aur=("${missing_official[@]}" "${aur_pkgs[@]}")
  if ((${#combined_aur[@]})); then
    local -A seen=()
    local -a uniq_aur=()
    for pkg in "${combined_aur[@]}"; do
      [[ -n "${seen[$pkg]:-}" ]] && continue
      seen["$pkg"]=1
      uniq_aur+=("$pkg")
    done
    combined_aur=("${uniq_aur[@]}")
  fi

  if ((${#combined_aur[@]})); then
    log "Installing ${#combined_aur[@]} AUR/unavailable-in-repo packages"
    if [[ -n "$aur_helper" ]]; then
      if ! "$aur_helper" -S --needed --noconfirm "${combined_aur[@]}"; then
        warn "Batch AUR install failed; retrying individually to skip unavailable packages"
        for pkg in "${combined_aur[@]}"; do
          if ! "$aur_helper" -S --needed --noconfirm "$pkg"; then
            warn "Failed to install AUR package: $pkg"
            failed+=("$pkg")
          fi
        done
      fi
    else
      warn "No AUR helper available; skipping: ${combined_aur[*]}"
      failed+=("${combined_aur[@]}")
    fi
  fi

  if command -v flatpak >/dev/null 2>&1; then
    log "Installing Flatpak apps"
    flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo || warn "Could not add flathub remote"
    while IFS= read -r app; do
      [[ -z "$app" || "$app" == \#* ]] && continue
      if ! flatpak install --user --noninteractive -y flathub "$app"; then
        warn "Failed to install Flatpak: $app"
        failed+=("flatpak:$app")
      fi
    done < "$SCRIPT_DIR/packages/flatpak.txt"
  else
    warn "flatpak not found, skipping Flatpak apps"
  fi

  if ((${#failed[@]})); then
    warn "Some packages failed to install: ${failed[*]}"
    warn "Review the output above and install these manually if needed."
  fi
}

backup_path() {
  local target="$1"
  [[ -e "$target" || -L "$target" ]] || return 0
  local rel="${target#"$HOME"/}"
  mkdir -p "$BACKUP_DIR/$(dirname "$rel")"
  mv "$target" "$BACKUP_DIR/$rel"
  printf '    backed up %s\n' "${target/#$HOME/~}"
}

install_path() {
  local src="$1" dest="$2"
  if [[ ! -e "$src" && ! -L "$src" ]]; then
    warn "Skipping missing source: $src"
    return 0
  fi
  mkdir -p "$(dirname "$dest")"
  backup_path "$dest"
  cp -a "$src" "$dest"
}

replace_home_in() {
  local target="$1"
  [[ "$HOME" == "$SOURCE_HOME" ]] && return 0
  if [[ -f "$target" ]]; then
    FROM="$SOURCE_HOME" TO="$HOME" perl -pi -e 's/\Q$ENV{FROM}\E/$ENV{TO}/g' "$target"
  elif [[ -d "$target" ]]; then
    { grep -rlZ -- "$SOURCE_HOME" "$target" 2>/dev/null || true; } \
      | xargs -0 -r env FROM="$SOURCE_HOME" TO="$HOME" perl -pi -e 's/\Q$ENV{FROM}\E/$ENV{TO}/g'
  fi
}

install_configs() {
  log "Installing oh-my-zsh"
  if [[ ! -d "$HOME/.oh-my-zsh" && ! -d "$HOME/.config/zsh/ohmyzsh" ]]; then
    git clone --depth=1 https://github.com/ohmyzsh/ohmyzsh.git "$HOME/.oh-my-zsh"
  else
    echo "    oh-my-zsh already present"
  fi
  log "Restoring shell and terminal configs"
  install_path "$SCRIPT_DIR/configs/zsh/.zshrc"     "$HOME/.zshrc"
  install_path "$SCRIPT_DIR/configs/zsh/.zprofile" "$HOME/.zprofile"
  install_path "$SCRIPT_DIR/configs/zsh/.zshenv"    "$HOME/.zshenv"
  install_path "$SCRIPT_DIR/configs/kitty"          "$HOME/.config/kitty"
  log "Restoring KDE configs"
  local item name
  for item in "$SCRIPT_DIR/configs/kde"/*; do
    [[ -e "$item" ]] || continue
    name="$(basename "$item")"
    install_path "$item" "$HOME/.config/$name"
    replace_home_in "$HOME/.config/$name"
  done
  for item in "$SCRIPT_DIR/configs/kde-local-share"/*; do
    [[ -e "$item" ]] || continue
    name="$(basename "$item")"
    install_path "$item" "$HOME/.local/share/$name"
  done
  for item in "$SCRIPT_DIR/configs/cachyos"/*; do
    [[ -e "$item" ]] || continue
    name="$(basename "$item")"
    install_path "$item" "$HOME/.config/$name"
    replace_home_in "$HOME/.config/$name"
  done

  log "Restoring wallpapers"
  mkdir -p "$HOME/Pictures"
  for item in "$SCRIPT_DIR/wallpapers"/*; do
    [[ -f "$item" ]] || continue
    install_path "$item" "$HOME/Pictures/$(basename "$item")"
  done

  log "Restoring fetch setup"
  install_path "$SCRIPT_DIR/fetch/config" "$HOME/.config/fetch/config"
  install_path "$SCRIPT_DIR/fetch/fastfetch/config.jsonc" "$HOME/.config/fastfetch/config.jsonc"
  if ! command -v fetch >/dev/null 2>&1; then
    mkdir -p "$HOME/.local/bin"
    install -m 755 "$SCRIPT_DIR/fetch/bin/fetch" "$HOME/.local/bin/fetch"
    echo "    installed fallback fetch binary to ~/.local/bin/fetch"
  fi

  if [[ "$(basename "${SHELL:-}")" != "zsh" ]] && command -v zsh >/dev/null 2>&1; then
    log "Setting zsh as default shell"
    sudo chsh -s "$(command -v zsh)" "$USER" || warn "Could not change shell automatically; run: chsh -s $(command -v zsh)"
  fi

  if [[ -d "$BACKUP_DIR" ]]; then
    log "Old configs backed up to $BACKUP_DIR"
  fi
}

if [[ "$MODE" == "all" || "$MODE" == "packages" ]]; then
  install_packages
fi
if [[ "$MODE" == "all" || "$MODE" == "configs" ]]; then
  install_configs
fi

log "Done."