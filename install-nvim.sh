#!/usr/bin/env bash
# Install Neovim and the tools this config needs on a Linux machine, with or without root.
#
#   ./install-nvim.sh               # user install into ~/.local (no root)
#   ./install-nvim.sh --system      # system install into /usr/local (sudo)
#   ./install-nvim.sh --force       # reinstall nvim even if a new enough one exists
#   ./install-nvim.sh --no-plugins  # skip headless plugin/parser/LSP bootstrap

set -euo pipefail

MIN_NVIM="0.11.0"
MODE=user
FORCE=0
PLUGINS=1

for arg in "$@"; do
    case "$arg" in
        --user) MODE=user ;;
        --system) MODE=system ;;
        --force) FORCE=1 ;;
        --no-plugins) PLUGINS=0 ;;
        -h|--help) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; exit 1 ;;
    esac
done

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'
ok()   { echo -e "${GREEN}✓${NC} $*"; }
warn() { echo -e "${YELLOW}!${NC} $*"; }
die()  { echo -e "${RED}✗${NC} $*" >&2; exit 1; }

[[ "$(uname -s)" == "Linux" ]] || die "Linux only (on macOS use: brew install neovim ripgrep fd tree-sitter-cli)"

if [[ "$MODE" == system ]]; then
    PREFIX=/usr/local
    SUDO=$([[ $EUID -eq 0 ]] && echo "" || echo sudo)
else
    PREFIX="$HOME/.local"
    SUDO=""
fi
BIN="$PREFIX/bin"
OPT="$PREFIX/opt"
$SUDO mkdir -p "$BIN" "$OPT"
export PATH="$BIN:$PATH"

case "$(uname -m)" in
    x86_64|amd64)  NVIM_ARCH=x86_64; RUST_ARCH=x86_64;  TS_ARCH=x64 ;;
    aarch64|arm64) NVIM_ARCH=arm64;  RUST_ARCH=aarch64; TS_ARCH=arm64 ;;
    *) die "Unsupported architecture: $(uname -m)" ;;
esac

if command -v curl &>/dev/null; then
    fetch() { curl -fsSL "$1"; }
elif command -v wget &>/dev/null; then
    fetch() { wget -qO- "$1"; }
else
    die "Need curl or wget"
fi

# Print the first asset URL of a repo's latest GitHub release matching a regex
gh_asset_url() {
    fetch "https://api.github.com/repos/$1/releases/latest" \
        | grep -oE '"browser_download_url": *"[^"]+"' \
        | grep -oE 'https://[^"]+' \
        | grep -E "$2" \
        | head -1
}

version_ge() {
    [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" == "$2" ]]
}

# ---------------------------------------------------------------- neovim

install_nvim_from() {
    local repo=$1 tmp
    tmp=$(mktemp -d)
    fetch "https://github.com/$repo/releases/latest/download/nvim-linux-$NVIM_ARCH.tar.gz" | tar -xz -C "$tmp"
    $SUDO rm -rf "$OPT/nvim"
    $SUDO mv "$tmp/nvim-linux-$NVIM_ARCH" "$OPT/nvim"
    $SUDO ln -sf "$OPT/nvim/bin/nvim" "$BIN/nvim"
    rm -rf "$tmp"
    "$BIN/nvim" --version &>/dev/null
}

current_nvim=$(command -v nvim &>/dev/null && nvim --version | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' || echo 0)
if [[ $FORCE -eq 0 ]] && version_ge "$current_nvim" "$MIN_NVIM"; then
    ok "nvim $current_nvim already installed ($(command -v nvim))"
else
    echo "Installing neovim into $OPT/nvim ..."
    if install_nvim_from neovim/neovim; then
        ok "nvim installed (official build)"
    else
        # neovim-releases builds against an older glibc for older distros (RHEL/CentOS, old Ubuntu)
        warn "official build won't run here (glibc too old?), trying neovim/neovim-releases"
        install_nvim_from neovim/neovim-releases || die "neither nvim build runs on this machine"
        ok "nvim installed (old-glibc build)"
    fi
fi

# ---------------------------------------------------------------- tools

install_tarball_bin() {
    local name=$1 repo=$2 pattern=$3 url tmp bin
    url=$(gh_asset_url "$repo" "$pattern") || true
    [[ -n "$url" ]] || { warn "could not find a $name release for $RUST_ARCH"; return 0; }
    tmp=$(mktemp -d)
    fetch "$url" | tar -xz -C "$tmp"
    bin=$(find "$tmp" -type f -name "$name" | head -1)
    $SUDO install -m 755 "$bin" "$BIN/$name"
    rm -rf "$tmp"
    ok "$name installed"
}

if command -v rg &>/dev/null; then
    ok "rg already installed"
else
    install_tarball_bin rg BurntSushi/ripgrep "ripgrep-.*-$RUST_ARCH-unknown-linux-musl\.tar\.gz$"
fi

if command -v fd &>/dev/null || command -v fdfind &>/dev/null; then
    ok "fd already installed"
else
    install_tarball_bin fd sharkdp/fd "fd-.*-$RUST_ARCH-unknown-linux-musl\.tar\.gz$"
fi

# nvim-treesitter (main branch) shells out to the tree-sitter CLI to build parsers
if command -v tree-sitter &>/dev/null; then
    ok "tree-sitter already installed"
else
    url=$(gh_asset_url tree-sitter/tree-sitter "/tree-sitter-linux-$TS_ARCH\.gz$") || true
    if [[ -n "$url" ]]; then
        tmp=$(mktemp -d)
        fetch "$url" | gunzip > "$tmp/tree-sitter"
        $SUDO install -m 755 "$tmp/tree-sitter" "$BIN/tree-sitter"
        rm -rf "$tmp"
        if tree-sitter --version &>/dev/null; then
            ok "tree-sitter installed"
        else
            warn "tree-sitter binary won't run here (glibc too old?); try: npm install -g tree-sitter-cli"
        fi
    else
        warn "could not find a tree-sitter release for $TS_ARCH"
    fi
fi

command -v cc &>/dev/null || command -v gcc &>/dev/null || command -v clang &>/dev/null \
    || warn "no C compiler found; treesitter parsers can't build (apt install build-essential / dnf install gcc)"
command -v unzip &>/dev/null || warn "unzip not found; mason can't install zip-packaged tools (e.g. stylua)"
command -v node &>/dev/null || warn "node not found; mason can't install pyright"
command -v go &>/dev/null || warn "go not found; mason can't install gopls"

# ---------------------------------------------------------------- config + plugins

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ ! -e "$HOME/.config/nvim/init.lua" ]]; then
    if command -v stow &>/dev/null; then
        (cd "$DOTFILES_DIR" && stow -R nvim)
        ok "nvim config stowed"
    else
        warn "nvim config not linked and stow missing; run ./install-terminal.sh"
        PLUGINS=0
    fi
fi

NVIM=$(command -v nvim)
if [[ $PLUGINS -eq 1 ]]; then
    echo "Installing plugins from lazy-lock.json ..."
    "$NVIM" --headless "+Lazy! restore" +qa
    echo "Building treesitter parsers and installing LSPs (this can take a few minutes) ..."
    NVIM_BOOTSTRAP=1 "$NVIM" --headless "+MasonInstall pyright lua-language-server gopls stylua" +qa
    echo ""
    ok "plugins bootstrapped"
fi

if [[ "$MODE" == user ]] && ! grep -qs 'local/bin' "$HOME/.zshrc" "$HOME/.bashrc" "$HOME/.profile"; then
    warn "add ~/.local/bin to PATH in your shell rc"
fi

ok "done: $("$NVIM" --version | head -1)"
