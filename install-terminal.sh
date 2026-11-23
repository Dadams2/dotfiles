#!/usr/bin/env bash
# Stow terminal configs without root. Pass --nvim to also install neovim + tools
# (into ~/.local, or /usr/local with --system).

set -e

INSTALL_NVIM=0
NVIM_ARGS=()
for arg in "$@"; do
    case "$arg" in
        --nvim) INSTALL_NVIM=1 ;;
        --system) NVIM_ARGS+=(--system) ;;
        *) echo "Unknown option: $arg" >&2; exit 1 ;;
    esac
done

# Install GNU Stow to ~/.local without root
mkdir -p "$HOME/.local/bin"
export PATH="$HOME/.local/bin:$PATH"
if ! command -v stow &>/dev/null; then
    tmp=$(mktemp -d)
    url=https://ftp.gnu.org/gnu/stow/stow-2.4.0.tar.gz
    if command -v wget &>/dev/null; then wget -qO- "$url"; else curl -fsSL "$url"; fi | tar -xz -C "$tmp"
    (cd "$tmp/stow-2.4.0" && ./configure --prefix="$HOME/.local" -q && make -s && make install -s)
    rm -rf "$tmp"
fi

# Get the dotfiles directory
DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DOTFILES_DIR"

# Stow packages
PACKAGES=(zsh bash tmux vim nvim kitty btop bottom git)

echo "Stowing dotfiles..."
for pkg in "${PACKAGES[@]}"; do
    if [ -d "$pkg" ]; then
        echo "  $pkg"
        stow -R "$pkg" || echo "  ! skipped $pkg (move the conflicting files aside and re-run)"
    fi
done

if [ "$INSTALL_NVIM" -eq 1 ]; then
    "$DOTFILES_DIR/install-nvim.sh" "${NVIM_ARGS[@]}"
fi

echo "Done!"
