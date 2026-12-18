# My Setup

Personal CachyOS/Arch Linux setup

## Requirements

- Arch-based distribution with `pacman` (CachyOS is the primary target).
- Run as a normal user, not root; the script uses `sudo` where needed.
- `git`, `sudo`, and network access.
- For package installation: `flatpak` if you want Flatpak apps. If neither
  `yay` nor `paru` is installed, `install.sh` bootstraps `yay-bin` from the AUR.

## Usage

```bash
./install.sh            # install packages + restore configs
./install.sh packages   # install packages
./install.sh configs    # restore configs
```

## Repository layout

```
.
├── install.sh                 # packages + config restore script
├── README.md
├── configs/
│   ├── cachyos/               # CachyOS hello configs
│   ├── kde/                   # ~/.config KDE files
│   ├── kde-local-share/       # ~/.local/share KDE additions:
│   │                          #   color scheme, service menu, knewstuff
│   │                          #   registries, Klear KWin script, Bad Orange
│   │                          #   effect, krunner-vscodeprojects source
│   ├── kitty/                 # kitty terminal config
│   └── zsh/                   # zsh startup files
├── fetch/                     # fetch + fastfetch configs and fallback binary
├── packages/                  # pacman.txt, aur.txt, flatpak.txt
└── wallpapers/                # copied to ~/Pictures
```