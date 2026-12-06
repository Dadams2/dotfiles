#!/usr/bin/env bash
# Install these dotfiles on AlmaLinux / RHEL 9 when the only network access is
# `git clone` (no release binaries, no raw/archive tarball downloads).
#
# Everything that would normally be downloaded as a prebuilt artifact is built
# from git clones instead:
#   - zsh4humans and its packages are seeded from clones, so `z4h init` never
#     needs to download anything (it only checks that $Z4H/<pkg> exists)
#   - gitstatusd (powerlevel10k's git status daemon) is built from source
#   - neovim is built from source, with its bundled deps made from clones
#   - nvim-treesitter parsers are compiled from clones with cc
#   - missing CLI tools are built with cargo / go when those toolchains work
#
# If git can't reach a host either, clone the repo elsewhere and copy it into
# $DOTFILES_SRC (default ~/.local/src) under the directory name the script
# reports; existing clones are reused.
#
#   ./install-alma.sh               # everything
#   ./install-alma.sh --no-sudo     # skip dnf (no root); build/link only
#   ./install-alma.sh --no-build    # don't build CLI tools / LSPs with cargo, go, npm
#   ./install-alma.sh --no-nvim     # skip neovim, its plugins and parsers
#
# Re-running is safe: clones are fetched, unchanged things are skipped.

set -uo pipefail

SUDO_OK=1
BUILD=1
NVIM=1
for arg in "$@"; do
    case "$arg" in
        --no-sudo) SUDO_OK=0 ;;
        --no-build) BUILD=0 ;;
        --no-nvim) NVIM=0 ;;
        -h|--help) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; exit 1 ;;
    esac
done

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'
ok()      { echo -e "${GREEN}✓${NC} $*"; }
warn()    { echo -e "${YELLOW}!${NC} $*"; }
err()     { echo -e "${RED}✗${NC} $*" >&2; }
section() { echo -e "\n${BLUE}==>${NC} $*"; }
have()    { command -v "$1" &>/dev/null; }

MANUAL=()
manual() { MANUAL+=("$*"); }

[[ "$(uname -s)" == "Linux" ]] || { err "Linux only"; exit 1; }

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${DOTFILES_SRC:-$HOME/.local/src}"
PREFIX="$HOME/.local"
BIN="$PREFIX/bin"
Z4H="${XDG_CACHE_HOME:-$HOME/.cache}/zsh4humans/v5"
NVIM_DATA="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
JOBS=$(nproc 2>/dev/null || echo 2)
NVIM_REF="${NVIM_REF:-stable}"
MIN_NVIM="0.11.0"
MIN_FZF="0.58.0"   # the fzf alias in .zshrc uses --style

mkdir -p "$SRC" "$BIN"
export PATH="$BIN:$HOME/.cargo/bin:$PATH"

version_ge() { [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" == "$2" ]]; }
cmd_version() { "$@" 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1; }

# fetch_src URL DIR [REF] [--blobless]
# Clone URL into DIR (or reuse an existing clone, e.g. one copied in by hand),
# then check out REF (branch, tag or commit) if given.
fetch_src() {
    local url=$1 dir=$2 ref=${3-} extra=()
    [[ ${4-} == --blobless ]] && extra=(--filter=blob:none)
    if [[ -d $dir/.git ]]; then
        # --force so moving tags like neovim's "stable" get updated
        git -C "$dir" fetch -q --tags --force origin 2>/dev/null || true
    else
        echo "  cloning $url"
        if ! git clone -q "${extra[@]}" "$url" "$dir"; then
            err "could not clone $url"
            manual "clone $url into $dir (then re-run)"
            return 1
        fi
    fi
    [[ -n $ref ]] || return 0
    local target=
    if git -C "$dir" rev-parse -q --verify "origin/$ref^{commit}" &>/dev/null; then
        target="origin/$ref"
    elif git -C "$dir" rev-parse -q --verify "$ref^{commit}" &>/dev/null; then
        target="$ref"
    elif git -C "$dir" fetch -q origin "$ref" 2>/dev/null; then
        target=FETCH_HEAD
    else
        err "$ref not found in $dir"
        manual "make $ref available in $dir (git -C $dir fetch origin $ref)"
        return 1
    fi
    git -C "$dir" -c advice.detachedHead=false checkout -q --force "$target"
}

latest_tag() {
    git -C "$1" tag -l --sort=-v:refname | grep -E '^v?[0-9]+\.[0-9]+\.[0-9]+$' | head -1
}

# ---------------------------------------------------------------- system packages

dnf_install() {
    # --skip-broken (strict=0) makes dnf skip names that don't exist in the enabled repos
    sudo dnf install -y -q --skip-broken "$@" || warn "dnf reported errors for: $*"
}

if [[ $SUDO_OK -eq 1 ]] && have dnf && { [[ $EUID -eq 0 ]] || sudo -v; }; then
    [[ $EUID -eq 0 ]] && sudo() { "$@"; }
    section "System packages (dnf)"

    dnf_install dnf-plugins-core epel-release
    sudo dnf config-manager --set-enabled crb 2>/dev/null || warn "could not enable the CRB repo"

    # Base: shell, editor, build tools for gitstatusd, neovim and treesitter parsers
    # (gitstatusd and lua-language-server link statically: glibc-static, libstdc++-static from CRB)
    dnf_install zsh tmux git git-lfs vim-enhanced make gcc gcc-c++ cmake ninja-build \
        glibc-static libstdc++-static gettext binutils unzip tar gzip xz curl file lsof tree which findutils procps-ng \
        util-linux-user perl python3 ncurses-term
    # EPEL tools used by the configs (any that are missing get built from source below)
    # (not neovim: EPEL's is too old for this config, it gets built from source)
    dnf_install stow fzf ripgrep fd-find bat eza zoxide git-delta btop xsel
    # Toolchains for building whatever EPEL lacks, and for the LSPs
    dnf_install golang cargo rust nodejs npm
else
    section "System packages"
    warn "skipping dnf (no sudo); missing tools will be built from source where possible"
fi

# Some repos pin a cross linker in .cargo/config.toml (e.g. StyLua on aarch64); use the host cc
if have rustc; then
    host_triple=$(rustc -vV | sed -n 's/^host: //p')
    export "CARGO_TARGET_$(echo "$host_triple" | tr '[:lower:]-' '[:upper:]_')_LINKER=cc"
fi

for t in git gcc make; do
    have "$t" || { err "$t is required"; exit 1; }
done

# ---------------------------------------------------------------- CLI tools from source

section "CLI tools"

# cargo_tool BIN REPO_URL: build BIN from the latest tag of a Rust repo if it's missing.
# Override the tag with <BIN>_REF=..., e.g. EZA_REF=v0.20.0 if the latest needs a newer rustc.
cargo_tool() {
    local bin=$1 url=$2 dir ref var
    if have "$bin"; then ok "$bin ($(command -v "$bin"))"; return 0; fi
    if [[ $BUILD -eq 0 ]] || ! have cargo; then
        warn "$bin missing"; manual "$bin: not in dnf repos; build from $url (cargo) or copy a binary into $BIN"
        return 1
    fi
    dir="$SRC/${url##*/}"
    fetch_src "$url" "$dir" || return 1
    var="$(echo "$bin" | tr '[:lower:]-' '[:upper:]_')_REF"
    ref="${!var:-$(latest_tag "$dir")}"
    fetch_src "$url" "$dir" "$ref" || return 1
    echo "  building $bin $ref with cargo (needs crates.io or a vendored/mirrored registry)"
    if cargo install -q --locked --root "$PREFIX" --path "$dir"; then
        ok "$bin built"
    else
        err "cargo build of $bin failed"
        manual "$bin: cargo build failed in $dir (crates.io unreachable? see 'Building Rust/Go tools offline' in README; old rustc? set ${var}=<older tag>)"
        return 1
    fi
}

cargo_tool rg     https://github.com/BurntSushi/ripgrep
cargo_tool fd     https://github.com/sharkdp/fd
cargo_tool bat    https://github.com/sharkdp/bat
cargo_tool eza    https://github.com/eza-community/eza
cargo_tool zoxide https://github.com/ajeetdsouza/zoxide
cargo_tool delta  https://github.com/dandavison/delta

# fzf: needed by z4h (completion, history) and the fzf alias, which needs >= MIN_FZF.
# Always clone it for fzf-preview.sh, which the alias uses and isn't packaged.
FZF_SRC="$SRC/fzf"
if fetch_src https://github.com/junegunn/fzf "$FZF_SRC"; then
    ln -sfn "$FZF_SRC/bin/fzf-preview.sh" "$BIN/fzf-preview.sh"
fi
fzf_v=$(have fzf && cmd_version fzf --version || echo 0)
if version_ge "$fzf_v" "$MIN_FZF"; then
    ok "fzf $fzf_v"
elif [[ $BUILD -eq 1 ]] && have go && [[ -d $FZF_SRC/.git ]]; then
    ref="${FZF_REF:-$(latest_tag "$FZF_SRC")}"
    echo "  building fzf $ref with go (have: $fzf_v; needs proxy.golang.org or GOPROXY/GOFLAGS=-mod=vendor)"
    if fetch_src https://github.com/junegunn/fzf "$FZF_SRC" "$ref" &&
        (cd "$FZF_SRC" && go build -ldflags "-s -w -X main.version=${ref#v} -X main.revision=src" -o "$BIN/fzf" .); then
        ok "fzf built"
    else
        err "go build of fzf failed"
        manual "fzf >= $MIN_FZF: go build failed in $FZF_SRC (Go modules unreachable? see README)"
    fi
else
    warn "fzf $fzf_v (< $MIN_FZF)"
    manual "fzf >= $MIN_FZF: build from $FZF_SRC with go, or copy a binary into $BIN"
fi

# ---------------------------------------------------------------- stow

section "Dotfiles"

STOW_PACKAGES=(zsh bash tmux vim nvim git btop bat scripts)
BACKUP="$HOME/.dotfiles-backup/$(date +%Y%m%d-%H%M%S)"

# Move real files that would block stow (e.g. Alma's default ~/.bashrc) into $BACKUP
backup_conflicts() {
    local pkg=$1 rel target
    while IFS= read -r rel; do
        rel=${rel#./}
        target="$HOME/$rel"
        [[ -e $target || -L $target ]] || continue
        [[ $target -ef "$DOTFILES_DIR/$pkg/$rel" ]] && continue
        [[ -d $target && ! -L $target ]] && continue
        mkdir -p "$BACKUP/$(dirname "$rel")"
        mv "$target" "$BACKUP/$rel"
        warn "moved existing ~/$rel to $BACKUP/"
    done < <(cd "$DOTFILES_DIR/$pkg" && find . \( -type f -o -type l \))
}

# Fallback when stow isn't available: per-file symlinks. `stow -D` still removes these.
link_pkg() {
    local pkg=$1 rel
    while IFS= read -r rel; do
        rel=${rel#./}
        mkdir -p "$HOME/$(dirname "$rel")"
        ln -sfn "$DOTFILES_DIR/$pkg/$rel" "$HOME/$rel"
    done < <(cd "$DOTFILES_DIR/$pkg" && find . \( -type f -o -type l \))
}

# Real dirs, so stow doesn't fold all of ~/.config into whichever package comes first
mkdir -p "$HOME/.config" "$HOME/.local/bin"
have stow || warn "stow not found; linking files directly"
for pkg in "${STOW_PACKAGES[@]}"; do
    [[ -d $DOTFILES_DIR/$pkg ]] || continue
    backup_conflicts "$pkg"
    if have stow; then
        (cd "$DOTFILES_DIR" && stow -R "$pkg") || { err "stow $pkg failed"; continue; }
    else
        link_pkg "$pkg"
    fi
    ok "$pkg"
done

# git: the config pages through delta; fall back to less when it couldn't be installed.
# This writes ~/.gitconfig (read after ~/.config/git/config), never the stowed file.
if ! have delta; then
    git config --file "$HOME/.gitconfig" core.pager "less -FRX"
    git config --file "$HOME/.gitconfig" interactive.diffFilter cat
    warn "delta missing: set core.pager=less in ~/.gitconfig (remove once delta is installed)"
fi

# ---------------------------------------------------------------- zsh4humans

section "zsh4humans (seeded from git, no downloads)"

ZSH_V=$(have zsh && cmd_version zsh --version || echo 0)
version_ge "$ZSH_V" 5.8 || { err "zsh >= 5.8 required (have $ZSH_V)"; manual "install zsh >= 5.8"; }

# seed_z4h NAME URL REF: export a clone into $Z4H/NAME like z4h's own tarball install
seed_z4h() {
    local name=$1 url=$2 ref=$3 src="$SRC/z4h/${1}" dst="$Z4H/$1" rev
    fetch_src "$url" "$src" "$ref" || return 1
    rev=$(git -C "$src" rev-parse HEAD)
    if [[ -f $dst/.dotfiles-rev && "$(<"$dst/.dotfiles-rev")" == "$rev" ]]; then
        ok "$name (up to date)"
        return 2
    fi
    rm -rf "$dst.tmp" && mkdir -p "$dst.tmp" &&
        git -C "$src" archive HEAD | tar -x -C "$dst.tmp" &&
        echo "$rev" >"$dst.tmp/.dotfiles-rev" &&
        rm -rf "$dst" && mv "$dst.tmp" "$dst" || { err "failed to seed $name"; return 1; }
    ok "$name"
}

# dirs z4h normally creates while installing
mkdir -p "$Z4H/cache/powerlevel10k/p10k-root" "$Z4H/tmp" "$Z4H/stickycache"

# z4h itself; z4h init runs its own self-postinstall on first start
seed_z4h zsh4humans https://github.com/romkatv/zsh4humans v5
[[ -f $SRC/z4h/zsh4humans/z4h.zsh ]] && cp "$SRC/z4h/zsh4humans/z4h.zsh" "$Z4H/z4h.zsh"

for pkg in zsh-history-substring-search zsh-autosuggestions zsh-completions zsh-syntax-highlighting; do
    seed_z4h "$pkg" "https://github.com/zsh4humans/$pkg" z4h-stable
done

# terminfo: z4h copies its entries into ~/.terminfo
seed_z4h terminfo https://github.com/romkatv/terminfo v1.4.0
for d in "$Z4H"/terminfo/[0-9a-f][0-9a-f]; do
    [[ -d $d ]] || continue
    hex=${d##*/}
    printf -v char "\\x$hex"
    mkdir -p "$HOME/.terminfo/$hex" "$HOME/.terminfo/$char"
    cp -- "$d"/* "$HOME/.terminfo/$hex/" && cp -- "$d"/* "$HOME/.terminfo/$char/" && rm -rf -- "$d"
done

# systemd completions: z4h fills in the libexec path of _systemctl
if [[ -x /usr/lib/systemd/systemd || -x /lib/systemd/systemd ]]; then
    seed_z4h systemd https://github.com/zsh4humans/systemd z4h-stable
    comp="$Z4H/systemd/shell-completion/zsh/_systemctl"
    sd=/usr/lib/systemd; [[ -x $sd/systemd ]] || sd=/lib/systemd
    if [[ -e $comp.in ]]; then
        sed -e "s|@rootlibexecdir@|$sd|g" -e 's|\\@|@|g' "$comp.in" >"$comp" && rm -f "$comp.in"
    fi
fi

# fzf: z4h's postinstall insists on downloading fzf 0.33.0; link the system/built one instead
seed_z4h fzf https://github.com/zsh4humans/fzf z4h-stable
mkdir -p "$Z4H/fzf/bin"
if have fzf; then
    ln -sfn "$(command -v fzf)" "$Z4H/fzf/bin/fzf"
    ok "z4h fzf -> $(command -v fzf)"
else
    err "no fzf binary: z4h's Tab completion and Ctrl+R need it"
fi

# powerlevel10k + gitstatusd built from source (libgit2 tarball made from a clone)
seed_z4h powerlevel10k https://github.com/zsh4humans/powerlevel10k z4h-stable
GS="$Z4H/powerlevel10k/gitstatus"
build_gitstatusd() {
    local ver sha tarball
    compgen -G "$GS/usrbin/gitstatusd*" >/dev/null && { ok "gitstatusd (already built)"; return 0; }
    for t in g++ cmake strip; do have $t || { err "gitstatusd needs $t"; return 1; }; done
    ver=$(. "$GS/build.info" && echo "$libgit2_version")
    fetch_src https://github.com/romkatv/libgit2 "$SRC/libgit2" "$ver" || return 1
    mkdir -p "$GS/deps"
    tarball="$GS/deps/libgit2-$ver.tar.gz"
    git -C "$SRC/libgit2" archive --format=tar.gz --prefix="libgit2-$ver/" HEAD >"$tarball" || return 1
    # git archive isn't byte-identical to GitHub's tarball; pin the sha of our own clone
    sha=$(sha256sum "$tarball" | cut -d' ' -f1)
    sed -i "s/^libgit2_sha256=.*/libgit2_sha256=\"$sha\"/" "$GS/build.info"
    echo "  building gitstatusd"
    (cd "$GS" && ./build >"$GS/build.log" 2>&1) || { err "gitstatusd build failed, see $GS/build.log"; return 1; }
    ok "gitstatusd built"
}
GITSTATUS_OK=0
build_gitstatusd && GITSTATUS_OK=1

# ~/.zshrc.pre is sourced by .zshrc right before `z4h init` (machine-local, not in the repo)
{
    echo "# Generated by install-alma.sh. z4h packages are seeded from git clones;"
    echo "# re-run the script to update them (z4h update would try to download)."
    echo "export GITSTATUS_AUTO_INSTALL=0"
    if [[ $GITSTATUS_OK -eq 0 ]]; then
        echo "# gitstatusd couldn't be built: use p10k's slower vcs_info fallback"
        echo "typeset -g POWERLEVEL9K_DISABLE_GITSTATUS=true"
    fi
} >"$HOME/.zshrc.pre"
ok "wrote ~/.zshrc.pre"
[[ $GITSTATUS_OK -eq 1 ]] || manual "gitstatusd: fix the build ($GS/build.log) and re-run; until then the prompt uses vcs_info"

# ---------------------------------------------------------------- neovim

build_nvim() {
    local src="$SRC/neovim" deps="$SRC/neovim-deps" name url out o r ref path args=()
    fetch_src https://github.com/neovim/neovim "$src" "$NVIM_REF" || return 1
    for t in cmake g++ make; do have $t || { err "neovim build needs $t"; return 1; }; done
    mkdir -p "$deps/tarballs"

    # Turn every bundled dep URL in deps.txt into a local tarball made from a git clone
    while read -r name url; do
        [[ $name == *_URL ]] || continue
        case $name in
            # not built on Linux with default options
            LUA_URL|WIN32YANK_*|GETTEXT_URL|LIBICONV_URL|WASMTIME_URL|UNCRUSTIFY_URL) continue ;;
        esac
        out="$deps/tarballs/${name%_URL}.tar.gz"
        if [[ $url =~ ^https://github\.com/([^/]+)/([^/]+)/archive/(.+)\.tar\.gz$ ]]; then
            o=${BASH_REMATCH[1]} r=${BASH_REMATCH[2]} ref=${BASH_REMATCH[3]}
            fetch_src "https://github.com/$o/$r" "$deps/$o-$r" "$ref" || return 1
            git -C "$deps/$o-$r" archive --format=tar.gz --prefix="$r-$ref/" HEAD >"$out" || return 1
        elif [[ $url =~ ^https://github\.com/([^/]+)/([^/]+)/raw/([^/]+)/(.+)$ ]]; then
            o=${BASH_REMATCH[1]} r=${BASH_REMATCH[2]} ref=${BASH_REMATCH[3]} path=${BASH_REMATCH[4]}
            fetch_src "https://github.com/$o/$r" "$deps/$o-$r" "" --blobless || return 1
            git -C "$deps/$o-$r" show "$ref:$path" >"$out" || return 1
        else
            err "don't know how to fetch $name from git: $url"
            manual "neovim dep $name: download $url elsewhere and pass -D$name=<file> (see build_nvim in install-alma.sh)"
            return 1
        fi
        args+=("-D$name=$out")
    done <"$src/cmake.deps/deps.txt"

    echo "  building neovim $NVIM_REF deps"
    rm -rf "$src/.deps" "$src/build"
    cmake -S "$src/cmake.deps" -B "$src/.deps" -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release \
        -DDEPS_IGNORE_SHA=ON "${args[@]}" >"$src/build-deps.log" 2>&1 &&
        cmake --build "$src/.deps" -j"$JOBS" >>"$src/build-deps.log" 2>&1 ||
        { err "neovim deps build failed, see $src/build-deps.log"; return 1; }
    echo "  building neovim"
    cmake -S "$src" -B "$src/build" -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$PREFIX" >"$src/build.log" 2>&1 &&
        cmake --build "$src/build" -j"$JOBS" >>"$src/build.log" 2>&1 &&
        cmake --install "$src/build" >>"$src/build.log" 2>&1 ||
        { err "neovim build failed, see $src/build.log"; return 1; }
    ok "neovim installed to $BIN/nvim"
}

# Compile the parsers listed in plugins/treesitter.lua from git clones straight into
# nvim-treesitter's install dir; it treats anything there as installed and won't download.
install_ts_parsers() {
    local ts="$NVIM_DATA/lazy/nvim-treesitter" site="$NVIM_DATA/site" langs lua specs
    [[ -d $ts ]] || { err "nvim-treesitter not installed (lazy restore failed?)"; return 1; }
    langs=$(sed -n '/nts.install({/,/})/p' "$DOTFILES_DIR/nvim/.config/nvim/lua/plugins/treesitter.lua" |
        grep -oE '"[a-z_]+"' | tr -d '"')
    [[ -n $langs ]] || { err "couldn't read parser list from treesitter.lua"; return 1; }

    lua=$(mktemp --suffix=.lua)
    cat >"$lua" <<'LUA'
-- print "lang url revision branch location queries generate" for langs + their requires
vim.opt.rtp:prepend(arg[1])
local parsers = require('nvim-treesitter.parsers')
local seen = {}
local function add(lang)
  if seen[lang] then return end
  seen[lang] = true
  local p = parsers[lang]
  if not p then io.stderr:write('unknown parser ' .. lang .. '\n') return end
  for _, r in ipairs(p.requires or {}) do add(r) end
  local i = p.install_info or {}
  io.stdout:write(table.concat({ lang, i.url or '-', i.revision or '-', i.branch or '-',
    i.location or '-', i.queries or '-', i.generate and '1' or '0' }, '\t'), '\n')
end
for k = 2, #arg do add(arg[k]) end
LUA
    # shellcheck disable=SC2086
    specs=$(nvim --headless --clean -l "$lua" "$ts" $langs) || { rm -f "$lua"; return 1; }
    rm -f "$lua"

    mkdir -p "$site/parser" "$site/parser-info" "$site/queries"
    local lang url rev branch loc queries gen repo dir so srcs objs f failed=0
    while IFS=$'\t' read -r lang url rev branch loc queries gen; do
        if [[ $url != - ]]; then
            so="$site/parser/$lang.so"
            if [[ -f $so && "$(cat "$site/parser-info/$lang.revision" 2>/dev/null)" == "$rev" ]]; then
                :
            else
                repo="$SRC/ts-parsers/${url##*/}"
                [[ $rev != - ]] || rev=$branch
                [[ $rev != - ]] || rev=main
                if ! fetch_src "$url" "$repo" "$rev"; then failed=1; continue; fi
                dir=$repo; [[ $loc != - ]] && dir="$repo/$loc"
                if [[ ! -f $dir/src/parser.c ]]; then
                    if [[ $gen == 1 ]] && have tree-sitter; then
                        (cd "$dir" && tree-sitter generate) || { failed=1; continue; }
                    else
                        err "$lang: no src/parser.c and no tree-sitter CLI to generate it"
                        manual "treesitter $lang: needs the tree-sitter CLI (cargo build in tree-sitter/cli)"
                        failed=1; continue
                    fi
                fi
                objs=()
                for f in "$dir"/src/parser.c "$dir"/src/scanner.c; do
                    [[ -f $f ]] || continue
                    cc -O2 -fPIC -std=gnu11 -I"$dir/src" -c "$f" -o "${f%.c}.o" && objs+=("${f%.c}.o")
                done
                if [[ -f $dir/src/scanner.cc ]]; then
                    c++ -O2 -fPIC -I"$dir/src" -c "$dir/src/scanner.cc" -o "$dir/src/scanner_cc.o" &&
                        objs+=("$dir/src/scanner_cc.o")
                fi
                if c++ -shared -o "$so.tmp" "${objs[@]}" && mv -f "$so.tmp" "$so"; then
                    echo "$rev" >"$site/parser-info/$lang.revision"
                    echo "  built $lang"
                else
                    err "failed to compile $lang parser"; failed=1
                fi
                rm -f "${objs[@]}"
                if [[ $queries != - ]]; then
                    rm -rf "$site/queries/$lang" && cp -r "$repo/$queries" "$site/queries/$lang"
                fi
            fi
        fi
        if [[ $queries == - && -d $ts/runtime/queries/$lang ]]; then
            [[ -L $site/queries/$lang ]] || rm -rf "$site/queries/$lang"
            ln -sfn "$ts/runtime/queries/$lang" "$site/queries/$lang"
        fi
    done <<<"$specs"
    [[ $failed -eq 0 ]] && ok "treesitter parsers"
}

if [[ $NVIM -eq 1 ]]; then
    section "Neovim"
    nvim_v=$(have nvim && cmd_version nvim --version || echo 0)
    if version_ge "$nvim_v" "$MIN_NVIM"; then
        ok "nvim $nvim_v ($(command -v nvim))"
    else
        [[ $nvim_v != 0 ]] && warn "nvim $nvim_v is older than $MIN_NVIM; building $NVIM_REF"
        build_nvim || manual "neovim >= $MIN_NVIM: build failed (see logs in $SRC/neovim)"
        hash -r
    fi

    if have nvim && version_ge "$(cmd_version nvim --version)" "$MIN_NVIM"; then
        section "Neovim plugins"
        # lazy.nvim installs everything over git. nvim-treesitter's startup install
        # tries curl and fails until the parsers below exist; that noise is harmless.
        nvim --headless "+Lazy! restore" +qa >/dev/null 2>&1
        [[ -d $NVIM_DATA/lazy/lazy.nvim ]] && ok "plugins restored from lazy-lock.json" ||
            { err "lazy.nvim bootstrap failed"; manual "nvim plugins: check git access to github.com, then run nvim"; }

        install_ts_parsers || manual "treesitter parsers: see errors above; affected languages fall back to regex highlighting"

        # blink.cmp can't download its prebuilt Rust matcher; build it or use the Lua one.
        # after/plugin/blink.lua reads this file.
        impl=lua
        blink="$NVIM_DATA/lazy/blink.cmp"
        if [[ $BUILD -eq 1 ]] && have cargo && [[ -d $blink ]]; then
            echo "  building blink.cmp fuzzy matcher with cargo"
            (cd "$blink" && cargo build -q --release) && impl=prefer_rust ||
                warn "blink.cmp cargo build failed; using the Lua matcher"
        fi
        echo "$impl" >"$NVIM_DATA/blink-fuzzy-impl"
        ok "blink.cmp fuzzy matcher: $impl"
    fi
fi

# ---------------------------------------------------------------- language servers

# mason can't download, but nvim uses any server on PATH (missing ones are skipped silently)
if [[ $NVIM -eq 1 && $BUILD -eq 1 ]]; then
    section "Language servers"

    if have lua-language-server; then
        ok "lua-language-server"
    elif have ninja; then
        luals="$SRC/lua-language-server"
        ref=$(fetch_src https://github.com/LuaLS/lua-language-server "$luals" >/dev/null && latest_tag "$luals")
        if [[ -n $ref ]] && fetch_src https://github.com/LuaLS/lua-language-server "$luals" "$ref" &&
            git -C "$luals" submodule -q update --init --recursive &&
            echo "  building lua-language-server $ref" &&
            (cd "$luals" && ./make.sh >"$luals/build.log" 2>&1); then
            printf '#!/bin/sh\nexec "%s/bin/lua-language-server" "$@"\n' "$luals" >"$BIN/lua-language-server"
            chmod +x "$BIN/lua-language-server"
            ok "lua-language-server built"
        else
            err "lua-language-server build failed"
            manual "lua-language-server: build failed (see $luals/build.log)"
        fi
    else
        manual "lua-language-server: needs ninja-build (CRB) to build from git"
    fi

    if have gopls; then
        ok "gopls"
    elif have go && fetch_src https://github.com/golang/tools "$SRC/golang-tools"; then
        ref=$(git -C "$SRC/golang-tools" tag -l 'gopls/v*' --sort=-v:refname | grep -E '^gopls/v[0-9.]+$' | head -1)
        if fetch_src https://github.com/golang/tools "$SRC/golang-tools" "$ref" &&
            (cd "$SRC/golang-tools/gopls" && go build -o "$BIN/gopls" .); then
            ok "gopls built"
        else
            manual "gopls: go build failed in $SRC/golang-tools/gopls (Go modules unreachable?)"
        fi
    else
        manual "gopls: needs go + Go module access"
    fi

    if have pyright-langserver; then
        ok "pyright"
    elif have npm && npm install -g -q --prefix "$PREFIX" pyright >/dev/null 2>&1; then
        ok "pyright installed with npm"
    else
        manual "pyright: needs npm registry access (npm install -g --prefix ~/.local pyright)"
    fi

    cargo_tool stylua https://github.com/JohnnyMorganz/StyLua
fi

# ---------------------------------------------------------------- report

section "Summary"
check() {
    local name=$1 bin=${2:-$1}
    if have "$bin"; then
        printf "  ${GREEN}✓${NC} %-22s %s\n" "$name" "$(command -v "$bin")"
    else
        printf "  ${RED}✗${NC} %-22s missing\n" "$name"
    fi
}
for t in zsh tmux git stow nvim fzf fzf-preview.sh rg fd bat eza zoxide delta btop xsel \
    lua-language-server gopls pyright-langserver stylua; do
    check "$t"
done
if compgen -G "$GS/usrbin/gitstatusd*" >/dev/null; then
    printf "  ${GREEN}✓${NC} %-22s %s\n" gitstatusd "$(compgen -G "$GS/usrbin/gitstatusd*" | head -1)"
else
    printf "  ${RED}✗${NC} %-22s missing (prompt uses vcs_info)\n" gitstatusd
fi

if [[ ${#MANUAL[@]} -gt 0 ]]; then
    echo -e "\n${YELLOW}Manual steps needed:${NC}"
    printf '  - %s\n' "${MANUAL[@]}"
fi

echo ""
[[ -d $BACKUP ]] && echo "Replaced files were backed up to $BACKUP"
[[ "$(basename "${SHELL:-}")" == zsh ]] || echo "Make zsh your login shell: chsh -s $(command -v zsh || echo /bin/zsh)"
echo "Then start a new shell: exec zsh"
