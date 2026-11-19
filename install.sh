#!/usr/bin/env bash
############################  SETUP PARAMETERS
app_name='leovim'
if [ -z "$APP_PATH" ]; then
    # resolve to the directory containing this script (BUG-002)
    APP_PATH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
fi
############################  BASIC SETUP TOOLS

msg() {
    printf '%b\n' "$1" >&2
}

note() {
    echo "==================================================================="
    msg "\33[30m\33[0m ${1}${2}"
    echo "==================================================================="
}

info() {
    msg "\33[33m[I]\33[0m ${1}${2}"
}

success() {
    msg "\33[32m[✔]\33[0m ${1}${2}"
}

error() {
    msg "\33[31m[✘]\33[0m ${1}${2}"
}

program_exists() {
    local ret='0'
    command -v $1 >/dev/null 2>&1 || { local ret='1'; }
    # fail on non-zero return value
    if [ "$ret" -ne 0 ]; then
        return 1
    fi
    return 0
}

cp_n() {
    if cp --help | grep -q 'update=none'; then
        cp --update=none "$@"
    else
        cp -n "$@"
    fi
}

variable_set() {
    if [ -z "$1" ]; then
        error "You must have your HOME environmental variable set to continue."
        exit 1
    fi
}

lnif() {
    if [ -e "$1" ]; then
        ln -sf "$1" "$2"
    fi
    ret="$?"
}
############################ SETUP FUNCTIONS
create_vimrc(){
    local vimrc="$1"
    if [ ! -f "$vimrc" ] && [ ! -L "$vimrc" ]; then
        cp "$APP_PATH/scripts/vimrc" "$vimrc"
        success "Setted up $vimrc"
    else
        info "$vimrc already exists, skipping"
    fi
}

create_symlinks() {
    local source_path="$1"
    local target_path="$2"
    lnif  "$source_path"  "$target_path"
    ret="$?"
    success "Setted up symlinks from $source_path to $target_path"
}

setup_pack() {
    info "Starting update/install plugins for $1"
    "$1" +PackUpdate +qall
    success "Successfully updated/installed plugins for $1"
}

############################ MAIN() #################################
variable_set "$HOME"
os="linux" # default value

OS=$(uname)
ARCH=$(uname -m)

if [ "$OS" = "Darwin" ]; then
    if [ "$ARCH" = "arm64" ]; then
        os="macos-arm64"
    elif [ "$ARCH" = "x86_64" ]; then
        os="macos-x64"
    fi
elif [ "$ARCH" = "aarch64" ] || [ "$ARCH" = "arm64" ]; then
    os="linux-arm64"
fi

# mkdir
mkdir -p "$HOME/.config/nvim" "$HOME/.local/bin"

# zed config
mkdir -p "$HOME/.config/zed"
ln -sf $APP_PATH/scripts/keymap.json $HOME/.config/zed/keymap.json

# z scripts is for history file browser
cp_n $APP_PATH/scripts/z.sh $HOME/.local/bin
# enhanced config
cp_n $APP_PATH/scripts/inputrc $HOME/.inputrc
# configrc: fish 登录 shell 走 conf.d 自动加载，其余 shell 用 ~/.configrc（bashrc/zshrc source）
if [ "$(basename "${SHELL:-}")" = "fish" ]; then
    mkdir -p $HOME/.config/fish/conf.d
    cp_n $APP_PATH/scripts/configrc.fish $HOME/.config/fish/conf.d/leovim.fish
else
    cp_n $APP_PATH/scripts/configrc $HOME/.configrc
fi
cp_n $APP_PATH/scripts/bash_profile $HOME/.bash_profile
note "Set links, create (neo)vim's configs, and cp start scripts"

# set links
if [ "$APP_PATH" == "$HOME/.leovim" ]; then
    info "leovim has been already installed in $HOME/.leovim"
else
    info "leovim is going to be linked to $HOME/.leovim"
    if [ -e "$HOME/.leovim" ] || [ -L "$HOME/.leovim" ]; then
        if [ -L "$HOME/.leovim" ] && [ "$(readlink "$HOME/.leovim")" == "$APP_PATH" ]; then
            info "$HOME/.leovim already links to $APP_PATH, keeping it"
        else
            backup="$HOME/.leovim.bak.$(date +%Y%m%d%H%M%S)"
            if mv "$HOME/.leovim" "$backup"; then
                note "Old $HOME/.leovim has been backed up to $backup"
            else
                error "Failed to backup $HOME/.leovim, abort for safety"
                exit 1
            fi
        fi
    fi
    create_symlinks "$APP_PATH" "$HOME/.leovim"
    success "leovim has been linked to $HOME/.leovim"
fi
create_symlinks "$APP_PATH/clean.sh" "$HOME/.leovim.clean"

# create config
create_vimrc "$HOME/.vimrc"
create_vimrc "$HOME/.config/nvim/init.vim"
[ ! -f $HOME/.gvimrc ] && echo '" set guifont=CascadiaCode\ Code:h11' > $HOME/.gvimrc && echo '" set guifont=CascadiaCode\ Nerd\ Font:h11.5' >> $HOME/.gvimrc

# vim run scripts
cp_n $APP_PATH/scripts/v.sh  $HOME/.local/bin
cp_n $APP_PATH/scripts/n.sh  $HOME/.local/bin
cp_n $APP_PATH/scripts/vi.sh $HOME/.local/bin
cp_n $APP_PATH/scripts/nv.sh $HOME/.local/bin
cp_n $APP_PATH/scripts/ni.sh $HOME/.local/bin

# dirdiff
cp_n $APP_PATH/scripts/dirdiff $HOME/.local/bin


# Empty means neovim installed fine (or was not attempted); "yes" makes the
# plugin step skip the Neovim launchers instead of silently pretending success.
nvim_install_failed=''
########################### install softwares #####################################

if [ $# -gt 0 ]; then
    mode=$1
    if [ $# -gt 1 ]; then
        installplug=$2
    else
        installplug="yes"
    fi
    # leotmux
    if [[ $mode == 'leotmux' ]]; then
        note "Install leotmux"
        if [ -d ~/.leotmux ]; then
            info "leotmux already installed."
            cd ~/.leotmux && git pull
        else
            git clone https://gitee.com/leoatchina/leotmux.git ~/.leotmux > /dev/null 2>&1
            ln -sf ~/.leotmux/tmux.conf ~/.tmux.conf
            success "leotmux installed"
        fi
        if [ -d ~/.tmux/plugins/tpm ]; then
            info "tpm already installed."
            cd ~/.tmux/plugins/tpm
            git pull
        else
            git clone https://github.com/tmux-plugins/tpm ~/.tmux/plugins/tpm
            success "tpm installed"
        fi
        if [ -d ~/.tmux/plugins/tmux-fzf ]; then
            info "tmux-fzf already installed."
            cd ~/.tmux/plugins/tmux-fzf
            git pull
        else
            git clone https://github.com/sainnhe/tmux-fzf ~/.tmux/plugins/tmux-fzf
            success "tmux-fzf installed"
        fi
        exit 0
    # copy configrc
    elif [[ $mode == 'rc' ]]; then
        if [ "$(basename "${SHELL:-}")" = "fish" ]; then
            # fish 登录 shell：只装 fish 版 configrc 到 conf.d（自动加载，不改 config.fish）
            mkdir -p $HOME/.config/fish/conf.d
            cp_n $APP_PATH/scripts/configrc.fish $HOME/.config/fish/conf.d/leovim.fish
            success "fish configrc installed to ~/.config/fish/conf.d/leovim.fish."
            exit 0
        elif [ $os == 'linux' ]; then
            if [ -f ~/.bashrc ]; then
                read -p "Do you want to move .bashrc? (y/n) " -n 1 -r
                echo
                if [[ $REPLY =~ ^[Yy]$ ]]; then
                    mv -f ~/.bashrc ~/.bashrc.bak
                    success "~/.bashrc moved."
                else
                    info "~/.bashrc not moved."
                fi
            fi
            if  [ ! -f ~/.bashrc ]; then
                cp $APP_PATH/scripts/bashrc $HOME/.bashrc
                success "bashrc copied."
            fi
        elif [ -f ~/.zshrc ]; then
            read -p "Do you want to move .zshrc? (y/n) " -n 1 -r
            echo
            if [[ $REPLY =~ ^[Yy]$ ]]; then
                mv -f ~/.zshrc ~/.zshrc.bak
                success "~/.zshrc moved."
            else
                info "~/.zshrc not moved."
            fi
            if [ ! -f ~/.zshrc ] && program_exists zsh; then
                cp $APP_PATH/scripts/zshrc $HOME/.zshrc
                success "zshrc copied."
            fi
        fi
        exit 0
    else
        note "Install softwares"
    fi
    # neovim
    if [[ $mode == 'all' || $mode == 'basic' || $mode == 'neovim' ]]; then
        case "$os" in
            'macos-arm64') nvim_platform='macos-arm64' ;;
            'macos-x64')   nvim_platform='macos-x64' ;;
            'linux-arm64') nvim_platform='linux-arm64' ;;
            *)             nvim_platform='linux-x86_64' ;;
        esac
        # The installer verifies the pinned checksum before extracting, keeps the
        # previous installation as a timestamped backup and rolls back on failure.
        if [ $mode == 'neovim' ]; then
            sh "$APP_PATH/scripts/install-neovim.sh" "$nvim_platform" --force || nvim_install_failed='yes'
        else
            sh "$APP_PATH/scripts/install-neovim.sh" "$nvim_platform" || nvim_install_failed='yes'
        fi
        if [ -n "$nvim_install_failed" ]; then
            error "neovim installation failed"
        fi
        if [ $mode == 'neovim' ]; then
            [ -z "$nvim_install_failed" ] && exit 0
            exit 1
        fi
    fi
    # z.lua
    if [[ $mode == 'all' || $mode == 'basic' || $mode == 'z.lua' ]]; then
        if [ -d ~/z.lua ]; then
            info "z.lua already installed."
            cd ~/z.lua && git pull
        else
            git clone https://github.com/skywind3000/z.lua ~/z.lua
            success "z.lua installed"
        fi
        [ $mode == 'z.lua' ] && exit 0
    fi
    # nvm
    if [[ $mode == 'all' || $mode == 'basic' || $mode == 'nvm' ]]; then
        export NVM_DIR="$([ -z "${XDG_CONFIG_HOME-}" ] && printf %s "${HOME}/.nvm" || printf %s "${XDG_CONFIG_HOME}/nvm")"
        NVM_VERSION="$(curl -fsSI https://github.com/nvm-sh/nvm/releases/latest | awk -F'/tag/' '/^location:/ {gsub("\r","",$2); print $2}')"
        if [[ -z "$NVM_VERSION" ]]; then
            error "failed to resolve latest nvm release version"
            exit 1
        fi
        curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" | bash
        info "nvm version ${NVM_VERSION} installed"
        if [[ -s "$NVM_DIR/nvm.sh" ]]; then
            . "$NVM_DIR/nvm.sh"
            nvm install 24
            nvm alias default 24
            nvm use 24
            nvm ls
            [ $mode == 'nvm' ] && exit 0
        else
            error "nvm installation failed: $NVM_DIR/nvm.sh not found"
            [ $mode == 'nvm' ] && exit 1
        fi
    fi
    # rust
    if [[ $mode == 'all' || $mode == 'rust' ]]; then
        if program_exists cargo; then
            info "Rust toolchain has been installed."
        else
            curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
        fi
        [ $mode == 'rust' ] && exit 0
    fi
    # gvm
    if [[ $mode == 'all' || $mode == 'gvm' ]]; then
        if program_exists gvm; then
            info "gvm has been installed."
        else
            bash < <(curl -s -S -L https://raw.githubusercontent.com/moovweb/gvm/master/binscripts/gvm-installer)
        fi
        [ $mode == 'gvm' ] && exit 0
    fi
else
    mode=normal
    installplug='yes'
fi


############################### clone unix tools ###################################
note "Install/update leovim.unix"
if [ -d ~/.leovim.unix ]; then
    cd ~/.leovim.unix && git pull > /dev/null 2>&1
    success "~/.leovim.unix updated"
else
    git clone https://gitee.com/leoatchina/leovim-unix ~/.leovim.unix > /dev/null 2>&1
    success "~/.leovim.unix cloned"
fi
################################ set optional config #############################
if [ -f $HOME/.vimrc.opt ];then
    info "$HOME/.vimrc.opt exists. You can modify it."
else
    cp $APP_PATH/conf.d/init/opt.vim $HOME/.vimrc.opt
    success "$HOME/.vimrc.opt copied."
fi

############################### install plugins ##################################
if [ $installplug != 'no' ]; then
    note "Install (neo)vim plugins"
    if [ -f $HOME/.vimrc.opt ]; then
        setup_pack "$HOME/.local/bin/vi.sh"
        # Neovim launchers need a working Neovim; skip them instead of failing
        # later with cascading plugin errors when the install above failed.
        if [ -z "$nvim_install_failed" ]; then
            # cmp
            setup_pack "$HOME/.local/bin/ni.sh"
            # blink
            setup_pack "$HOME/.local/bin/nv.sh"
        else
            info "skipped neovim plugin setup because neovim installation failed"
        fi
    else
        setup_pack "vim"
    fi
fi
############################### copyright ##################################
echo
success "Thanks for installing leoatchina's vim config. `date +%Y` https://github.com/leoatchina/leovim"
