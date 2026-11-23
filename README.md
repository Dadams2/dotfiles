
# Dotfiles

Personal dotfiles managed with [GNU Stow](https://www.gnu.org/software/stow/).

## Installation

### macOS

```bash
git clone git@github.com:Dadams2/dotfiles.git ~/.dotfiles
cd ~/.dotfiles
./bootstrap-macos.sh  # Install packages
./install-macos.sh    # Stow configs
```

### Linux

```bash
git clone git@github.com:Dadams2/dotfiles.git ~/.dotfiles
cd ~/.dotfiles
./bootstrap-linux.sh  # Install packages
./install-linux.sh    # Stow configs
```


### Remote dev server (no root)

```bash
git clone https://github.com/Dadams2/dotfiles.git ~/.dotfiles
~/.dotfiles/install-terminal.sh --nvim            # stow configs + nvim, rg, fd, tree-sitter into ~/.local
~/.dotfiles/install-terminal.sh --nvim --system   # same, but nvim + tools into /usr/local via sudo
```

`install-nvim.sh` can also be run on its own. It falls back to an old-glibc build of nvim on older distros
and bootstraps plugins, treesitter parsers and LSPs headlessly. Mason needs `node` (pyright), `go` (gopls)
and `unzip` (stylua); parsers need a C compiler.

### Port forwarding (VS Code-style)

I always liked the way that vscode nicely auto-forwarded ports for various local development things on your machine.

`pf` (in the `scripts` package, on the local machine) forwards remote ports over a shared SSH connection:

```bash
pf devbox -w          # auto-forward every port the remote starts listening on (>= 1024)
pf devbox 3000 8080   # forward specific ports
pf devbox -c 3000     # stop a forward
pf devbox -x          # close the connection and all forwards
```

On Tailscale hosts no forwarding is needed: open `http://<host>:<port>` directly (bind the server to `0.0.0.0`).

## Included Configs

- **zsh, bash** - Shell configurations
- **tmux** - Terminal multiplexer
- **vim, nvim** - Text editors
- **scripts** - Helper scripts in `~/.local/bin`
- **kitty** - Terminal emulator
- **btop, bottom** - System monitors
- **git** - Git configuration

Linux also includes: i3, polybar, rofi, dunst, redshift, alacritty, cava, paru

## Uninstall

```bash
./uninstall.sh
```

## Manual Stow

```bash
stow zsh        # Install zsh config
stow -D zsh     # Remove zsh symlinks
```

