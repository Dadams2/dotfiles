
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

### AlmaLinux / RHEL 9 with git-only network access

For hosts that can `git clone` but can't download release binaries or tarballs:

```bash
git clone https://github.com/Dadams2/dotfiles.git ~/.dotfiles
~/.dotfiles/install-alma.sh              # dnf + EPEL, then build the rest from git clones
~/.dotfiles/install-alma.sh --no-sudo    # no root: skip dnf
```

It installs what it can from dnf (BaseOS, AppStream, CRB, EPEL), then builds everything else from git
clones under `~/.local/src`:

- zsh4humans and its packages (powerlevel10k, autosuggestions, etc.) are seeded into `~/.cache/zsh4humans`,
  so `z4h init` never downloads. Use the script to update them, not `z4h update`.
- gitstatusd (powerlevel10k's git status daemon) is built from source. If that fails, the prompt falls back to
  vcs_info.
- Neovim is built from source when dnf's is older than 0.11. Its bundled deps are made from git clones.
- Treesitter parsers are compiled from git clones, and plugins come from lazy-lock.json over git.
- Missing CLI tools (rg, fd, bat, eza, zoxide, delta, fzf) and LSPs (lua-language-server, gopls, pyright,
  stylua) are built with cargo, go or npm if those can reach their registries.

At the end it prints a summary and a list of manual steps. If git can't reach a host either, clone the repo on
another machine and copy it into `~/.local/src/<name>`. The script reuses existing clones.

#### Building the components by hand

These are the steps the script runs, for when one of them fails or you want to do it yourself. They assume
`SRC=~/.local/src`, with `~/.local/bin` on `PATH`.

**System packages.** Enable EPEL and CRB first. CRB has `ninja-build` and the static libraries that
gitstatusd and lua-language-server link against.

```bash
sudo dnf install -y dnf-plugins-core epel-release
sudo dnf config-manager --set-enabled crb
sudo dnf install -y zsh tmux git git-lfs vim-enhanced make gcc gcc-c++ cmake ninja-build \
    glibc-static libstdc++-static gettext binutils unzip tar file lsof tree util-linux-user perl ncurses-term
sudo dnf install -y --skip-broken stow fzf ripgrep fd-find bat eza zoxide git-delta btop xsel
sudo dnf install -y golang cargo rust nodejs npm   # only needed to build tools/LSPs below
```

Don't install EPEL's `neovim`. It's too old for this config.

**Dotfiles.** Move aside any files that conflict (e.g. Alma's default `~/.bashrc`), then:

```bash
mkdir -p ~/.config ~/.local/bin   # so stow doesn't fold all of ~/.config into one package
cd ~/.dotfiles && stow zsh bash tmux vim nvim git btop bat scripts
```

**zsh4humans.** z4h counts a package as installed if `$Z4H/<name>` exists. Export each package from a
clone at the ref z4h would download:

```bash
Z4H=~/.cache/zsh4humans/v5
mkdir -p $Z4H/cache/powerlevel10k/p10k-root $Z4H/tmp $Z4H/stickycache
seed() {  # seed NAME URL REF
    git clone -q "$2" "$SRC/z4h/$1" && git -C "$SRC/z4h/$1" checkout -q "$3" &&
    rm -rf "$Z4H/$1" && mkdir -p "$Z4H/$1" && git -C "$SRC/z4h/$1" archive HEAD | tar -x -C "$Z4H/$1"
}
seed zsh4humans https://github.com/romkatv/zsh4humans origin/v5
cp $SRC/z4h/zsh4humans/z4h.zsh $Z4H/z4h.zsh
for p in zsh-history-substring-search zsh-autosuggestions zsh-completions zsh-syntax-highlighting \
         powerlevel10k fzf systemd; do
    seed $p https://github.com/zsh4humans/$p origin/z4h-stable
done
seed terminfo https://github.com/romkatv/terminfo v1.4.0
```

Then do z4h's post-install steps:

```bash
# terminfo: copy the entries into ~/.terminfo
for d in $Z4H/terminfo/[0-9a-f][0-9a-f]; do
    hex=${d##*/}; printf -v c "\\x$hex"
    mkdir -p ~/.terminfo/$hex ~/.terminfo/$c && cp $d/* ~/.terminfo/$hex/ && cp $d/* ~/.terminfo/$c/ && rm -rf $d
done
# systemd: fill in the libexec path of the _systemctl completion
f=$Z4H/systemd/shell-completion/zsh/_systemctl
sed -e 's|@rootlibexecdir@|/usr/lib/systemd|g' -e 's|\\@|@|g' $f.in > $f && rm $f.in
# fzf: z4h would download fzf 0.33; point it at yours instead
mkdir -p $Z4H/fzf/bin && ln -sfn "$(command -v fzf)" $Z4H/fzf/bin/fzf
# stop gitstatus from trying to download its daemon (.zshrc sources this before z4h init)
echo 'export GITSTATUS_AUTO_INSTALL=0' > ~/.zshrc.pre
```

**gitstatusd** (the prompt's git status daemon). Its build script wants a libgit2 tarball with a pinned
sha256. A tarball made with `git archive` isn't byte-identical to GitHub's, so pin the sha of your own:

```bash
GS=$Z4H/powerlevel10k/gitstatus
ver=$(. $GS/build.info && echo $libgit2_version)
git clone -q https://github.com/romkatv/libgit2 $SRC/libgit2 && git -C $SRC/libgit2 checkout -q $ver
mkdir -p $GS/deps
git -C $SRC/libgit2 archive --format=tar.gz --prefix=libgit2-$ver/ HEAD > $GS/deps/libgit2-$ver.tar.gz
sed -i "s/^libgit2_sha256=.*/libgit2_sha256=\"$(sha256sum $GS/deps/libgit2-$ver.tar.gz | cut -d' ' -f1)\"/" $GS/build.info
(cd $GS && ./build)   # produces usrbin/gitstatusd-linux-<arch>
```

If it won't build, add `typeset -g POWERLEVEL9K_DISABLE_GITSTATUS=true` to `~/.zshrc.pre`. The prompt then
uses the slower vcs_info instead.

**Neovim.** Neovim's deps build downloads tarballs listed in `cmake.deps/deps.txt`. Pass
`-D<NAME>_URL=<local file>` for each one, built from a clone at the same ref:

```bash
git clone https://github.com/neovim/neovim $SRC/neovim && cd $SRC/neovim && git checkout stable
mkdir -p $SRC/neovim-deps/tarballs && args=()
while read -r name url; do
    [[ $name == *_URL ]] || continue
    case $name in LUA_URL|WIN32YANK_*|GETTEXT_URL|LIBICONV_URL|WASMTIME_URL|UNCRUSTIFY_URL) continue ;; esac
    out=$SRC/neovim-deps/tarballs/${name%_URL}.tar.gz
    if [[ $url =~ github\.com/([^/]+)/([^/]+)/archive/(.+)\.tar\.gz$ ]]; then    # repo archive at a ref
        o=${BASH_REMATCH[1]} r=${BASH_REMATCH[2]} ref=${BASH_REMATCH[3]} d=$SRC/neovim-deps/$o-$r
        [[ -d $d ]] || git clone -q https://github.com/$o/$r $d
        git -C $d checkout -q $ref && git -C $d archive --format=tar.gz --prefix=$r-$ref/ HEAD > $out
    elif [[ $url =~ github\.com/([^/]+)/([^/]+)/raw/([^/]+)/(.+)$ ]]; then     # file committed to a repo
        o=${BASH_REMATCH[1]} r=${BASH_REMATCH[2]} d=$SRC/neovim-deps/$o-$r
        [[ -d $d ]] || git clone -q --filter=blob:none https://github.com/$o/$r $d
        git -C $d show "${BASH_REMATCH[3]}:${BASH_REMATCH[4]}" > $out
    fi
    args+=(-D$name=$out)
done < cmake.deps/deps.txt
cmake -S cmake.deps -B .deps -DCMAKE_BUILD_TYPE=Release -DDEPS_IGNORE_SHA=ON "${args[@]}" && cmake --build .deps -j
cmake -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=$HOME/.local && cmake --build build -j
cmake --install build
```

Then install the plugins (lazy.nvim uses git): `nvim --headless "+Lazy! restore" +qa`.

**Treesitter parsers.** nvim-treesitter downloads parser tarballs with curl. Instead, compile each parser
from a clone into `~/.local/share/nvim/site/parser/`. nvim-treesitter treats anything there as installed.
To find a parser's repo and revision:

```bash
nvim --headless --clean --cmd 'set rtp^=~/.local/share/nvim/lazy/nvim-treesitter' \
    -c 'lua local i = require("nvim-treesitter.parsers").python.install_info; print(i.url, i.revision, i.location)' +q
```

Then clone it, check out that revision and compile (`cd` into `location` first if one is set):

```bash
site=~/.local/share/nvim/site; mkdir -p $site/parser $site/parser-info $site/queries
git clone -q https://github.com/tree-sitter/tree-sitter-python $SRC/ts-parsers/tree-sitter-python
cd $SRC/ts-parsers/tree-sitter-python && git checkout -q v0.25.0
cc -O2 -fPIC -shared -std=gnu11 -Isrc src/parser.c src/scanner.c -o $site/parser/python.so   # omit scanner.c if absent
echo v0.25.0 > $site/parser-info/python.revision
ln -sfn ~/.local/share/nvim/lazy/nvim-treesitter/runtime/queries/python $site/queries/python
```

Do the same for each language in `lua/plugins/treesitter.lua`, plus anything they list in `requires`.
Query-only languages (`ecma`, `jsx`, `html_tags`) just need the `queries` symlink.

**blink.cmp fuzzy matcher.** blink normally downloads a prebuilt Rust library. Build it, or use the Lua
matcher:

```bash
(cd ~/.local/share/nvim/lazy/blink.cmp && cargo build --release) &&
    echo prefer_rust > ~/.local/share/nvim/blink-fuzzy-impl ||
    echo lua > ~/.local/share/nvim/blink-fuzzy-impl
```

**fzf.** The `fzf` alias in `.zshrc` uses `--style`, which needs fzf ≥ 0.58. `fzf-preview.sh` comes from
the repo:

```bash
git clone https://github.com/junegunn/fzf $SRC/fzf && cd $SRC/fzf && git checkout <latest tag>
ln -sfn $SRC/fzf/bin/fzf-preview.sh ~/.local/bin/
go build -ldflags "-s -w -X main.version=<tag without v>" -o ~/.local/bin/fzf .   # if dnf's fzf is too old
```

**Rust CLI tools** (whatever dnf lacks): clone, check out the latest tag, then run
`cargo install --locked --root ~/.local --path .`:

| Tool | Repo |
|---|---|
| rg | https://github.com/BurntSushi/ripgrep |
| fd | https://github.com/sharkdp/fd |
| bat | https://github.com/sharkdp/bat |
| eza | https://github.com/eza-community/eza |
| zoxide | https://github.com/ajeetdsouza/zoxide |
| delta | https://github.com/dandavison/delta |
| stylua | https://github.com/JohnnyMorganz/StyLua |

If a tag needs a newer rustc than Alma's, use an older tag. StyLua's `.cargo/config.toml` pins a cross linker
on aarch64; override it with `CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=cc`.

Without delta, point git's pager at less. This writes `~/.gitconfig`, which overrides the stowed config:

```bash
git config --file ~/.gitconfig core.pager "less -FRX"
git config --file ~/.gitconfig interactive.diffFilter cat
```

**Language servers.** Mason can't download, but Neovim uses any server on `PATH`.

```bash
# lua-language-server: everything comes from git submodules; needs ninja-build + static libstdc++
git clone https://github.com/LuaLS/lua-language-server $SRC/lua-language-server && cd $SRC/lua-language-server
git checkout <latest tag> && git submodule update --init --recursive && ./make.sh
printf '#!/bin/sh\nexec %s/bin/lua-language-server "$@"\n' "$PWD" > ~/.local/bin/lua-language-server
chmod +x ~/.local/bin/lua-language-server

# gopls (needs Go modules)
git clone https://github.com/golang/tools $SRC/golang-tools && cd $SRC/golang-tools
git checkout <latest gopls/vX.Y.Z tag> && cd gopls && go build -o ~/.local/bin/gopls .

# pyright (needs the npm registry)
npm install -g --prefix ~/.local pyright
```

**When crates.io, the Go proxy or npm are blocked.** cargo and go also fetch dependencies from their
registries. Vendor them on a connected machine, copy the whole source tree over, and build offline:

```bash
# Rust: on the connected machine, in the repo
mkdir -p .cargo && cargo vendor >> .cargo/config.toml
# then on the Alma host
cargo install --locked --offline --root ~/.local --path .

# Go: on the connected machine
go mod vendor
# then on the Alma host
go build -mod=vendor -o ~/.local/bin/<tool> .
```

For pyright, run `npm pack pyright` on a connected machine, copy the `.tgz` over, then
`npm install -g --prefix ~/.local ./pyright-*.tgz`.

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

