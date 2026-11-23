# ------------------------------------------------------------------------
# fish 版 configrc —— 与 scripts/configrc (bash) 功能对齐
# 由 install.sh 在登录 shell 为 fish 时复制到 ~/.config/fish/conf.d/leovim.fish（自动加载）
# ------------------------------------------------------------------------

function command_exists --description "check commands exist"
    command -v $argv >/dev/null 2>&1
end

set -gx EDITOR vim
set -gx TERMINAL ghostty
set -gx TERM xterm-256color

# enable color support of ls and also add handy aliases
# 注意: fish 里 alias 包装同名命令会递归，一律 command 前缀指向真身
if test -x /usr/bin/dircolors
    alias ls 'command ls --color=auto'
    alias ll 'command ls -lh --color=auto'
    alias lsa 'command ls -alh --color=auto'
    alias llt 'command ls -lthr --color=auto'
    alias llT 'command ls -lth --color=auto'
    alias lls 'command ls -lShr --color=auto'
    alias llS 'command ls -lSh --color=auto'
    alias dir 'command dir --color=auto'
    alias vdir 'command vdir --color=auto'
    alias grep 'command grep --color=auto'
    alias fgrep 'command fgrep --color=auto'
    alias egrep 'command egrep --color=auto'
else
    alias ll 'command ls -lh'
    alias lsa 'command ls -alh'
    alias llt 'command ls -lthr'
    alias llT 'command ls -lth'
    alias lls 'command ls -lShr'
    alias llS 'command ls -lSh'
end

set -gx GOROOT $HOME/go
if test -d $GOROOT
    fish_add_path --prepend $GOROOT/bin
    set -gx GOBIN $GOROOT/bin
end

set -gx GOPATH $HOME/gopath
if test -d $GOPATH
    fish_add_path --prepend $GOPATH/bin
    set -gx GOBIN $GOPATH/bin
end

# export NODEPATH=$HOME/.local/node
# export PATH=$HOME/.local/vim9/bin $HOME/.local/tmux/bin
# export PATH=$HOME/.local/ctags/bin $HOME/.local/gtags/bin
# export PATH=$HOME/.cargo/bin $HOME/.bun/bin
# bash 版为无条件前置（目录不存在也在 PATH）；fish 用去重前插对齐
if not contains $HOME/.local/bin $PATH
    set -gx PATH $HOME/.local/bin $PATH
end

alias .. 'cd ..'

function MV --description "rsync-move files/dirs into a target dir (last arg)"
    if test (count $argv) -lt 2
        echo "Usage: MV source1 [source2 ...] target"
        echo "       source can be file or directory"
        return 1
    end

    set -l target $argv[-1]
    if not test -d "$target"
        echo "Error: target '$target' is not a directory"
        return 2
    end
    set target (string trim --right --chars=/ -- "$target")

    for src in $argv[1..-2]
        if not test -e "$src"
            echo "Warning: source '$src' does not exist, skipping."
            continue
        end

        if test -f "$src"
            echo "Moving file '$src' to '$target' ..."
            rsync -avhPL --remove-source-files --size-only "$src" "$target"
            echo "Finished moving file '$src' to '$target/'"
        else if test -d "$src"
            set src (string trim --right --chars=/ -- "$src")
            echo "Moving directory '$src' to '$target' ..."
            rsync -avhPL --remove-source-files --size-only "$src" "$target"
            find "$src" -type d -empty -delete 2>/dev/null
            set -l rest (ls -A "$src" 2>/dev/null)
            if test -d "$src"; and test -z "$rest"
                rmdir "$src"
            end
            echo "Finished moving directory '$src' to '$target'"
        else
            echo "Warning: source '$src' is neither a file nor a directory, skipping."
        end
    end
end

function SYNC --description "rsync-sync files/dirs into target dir, pruning extras"
    if test (count $argv) -lt 2
        echo "Usage: SYNC source1 [source2 ...] target"
        echo "       source can be file or directory"
        echo "       syncs files/directories to target and removes extra files in target"
        return 1
    end

    set -l target (string trim --right --chars=/ -- "$argv[-1]")
    if not test -d "$target"
        echo "Error: target '$target' is not a directory"
        return 2
    end

    for src in $argv[1..-2]
        if not test -e "$src"
            echo "Warning: source '$src' does not exist, skipping."
            continue
        end

        if test -f "$src"
            echo "Syncing file '$src' to '$target' ..."
            rsync -avhPL --size-only --delete "$src" "$target"
            echo "Finished syncing file '$src' to '$target'"
        else if test -d "$src"
            set src (string trim --right --chars=/ -- "$src")
            echo "Syncing directory '$src' to '$target' ..."
            rsync -avhPL --size-only --delete "$src" "$target"
            echo "Finished syncing directory '$src' to '$target'"
        else
            echo "Warning: source '$src' is neither a file nor a directory, skipping."
        end
    end
end

alias CL 'cd ~/.leovim'
alias CO 'cd ~/.leovim.d'
alias CM 'cd ~/miniconda3'
# alias CD 'cd ~/docker'

alias GR 'cd (git rev-parse --show-toplevel 2>/dev/null)'

# 每个顶层条目打一行 git log；bash 流水线原样走 bash -c（转义太绕，不值得翻成 fish）
function GIT --description "git log one-liner for each top-level entry"
    bash -c '\ls -A --group-directories-first -1 | while IFS= read -r line; do git log --color --format="$(\ls -d -F --color "$line") =} %C(bold black)▏%Creset%Cred%h %Cgreen(%cr)%Creset =} %C(bold black)▏%Creset%s %C(bold blue)<%an>%Creset" --abbrev-commit --max-count 1 HEAD -- "$line"; done | awk -F\'=}\' \'{ nf[NR]=NF; for (i = 1; i <= NF; i++) { cell[NR,i] = $i; gsub(/\033\[([[:digit:]]+(;[[:digit:]]+)*)?[mK]/, "", $i); len[NR,i] = l = length($i); if (l > max[i]) max[i] = l; } } END { for (row = 1; row <= NR; row++) { for (col = 1; col < nf[row]; col++) printf "%s%*s%s", cell[row,col], max[col]-len[row,col], "", OFS; print cell[row,nf[row]]; } }\''
end

alias RG 'rg --no-heading'

alias tmp 'cd /tmp'
alias disks 'df -lh | head -1; df -lh | sort | grep -vE \'^/srv\' | grep -E \'/home|/srv|/export|/data|/mnt|/media|/docker|/work|/$\''
# alias clash 前缀式环境变量是 bash 语法，fish 不支持，未翻译

alias v 'bash ~/.local/bin/v.sh'
alias n 'bash ~/.local/bin/n.sh'
alias ni 'bash ~/.local/bin/ni.sh'
alias nv 'bash ~/.local/bin/nv.sh'
alias nn 'bash ~/.local/bin/nn.sh'
# alias vi 'bash ~/.local/bin/vi.sh'

# Z jumps command（z.lua 原生支持 fish）
if command_exists lua; and test -f ~/z.lua/z.lua
    # fish 里 eval (cmd) 会把多行输出拍平成一行，z.lua 生成的 _zlua 函数直接语法报废；必须管道进 source
    lua ~/z.lua/z.lua --init fish once enhanced | source
    alias zz 'z -c'
    alias zr 'z -r'
    alias zt 'z -t'
    alias zl 'z -l'
    alias ze 'z -e'
    alias zi 'z -i'
    alias zf 'z -I'
    alias zb 'z -b'
end

# bash 版 z.sh 不适用于 fish；跳转由上方 z.lua 提供

# conda 懒加载: fish 不读 bash 的 conda init 块；首次调用 conda 时自动跑 shell.fish hook
# （等效 conda init fish 的功能，但不在每次启动时跑 python，零启动开销）
# 依赖: ~/miniconda3（con 造链接类别名 cfi/cpi/CM 同样假定该路径）
function conda --description 'conda 懒加载: 首次调用自动初始化 fish 集成'
    set -l hook (/home/leo/miniconda3/bin/conda "shell.fish" hook | string collect)
    if test -n "$hook"
        eval $hook
        conda $argv
    else
        /home/leo/miniconda3/bin/conda $argv
    end
end

function en --description "conda activate env picked via fzf"
    conda activate (conda info --env | grep -v "^#" | fzf --reverse | awk '{print $NF}')
end

function d2c --description "docker pull image and import into containerd namespace"
    if test (count $argv) -lt 1
        echo "====== please input image name ======="
        return
    end
    set -l img $argv[1]
    set -l ns k8s.io
    if test (count $argv) -gt 1
        set ns $argv[2]
    end
    set -l cmd "docker pull $img && docker save $img | ctr -n=$ns images import -"
    echo $cmd
    eval "$cmd"
end

alias cfi 'cd $HOME/miniconda3/bin && ./conda install -c conda-forge'
alias cpi 'cd $HOME/miniconda3/bin && ./pip install'

# link conda binaries to ~/.local/bin
function lnc --description "link ~/miniconda3/bin/<name> into ~/.local/bin"
    if test (count $argv) -lt 1; or test (count $argv) -gt 2
        echo "Error: Function requires 1 or 2 parameters"
        return 1
    end

    if string match -qr '[/\\\\\'"]' -- $argv[1]
        echo "Error: First parameter contains quotes or slashes"
        return 1
    end
    if string match -qr '[^a-zA-Z0-9_.-]' -- $argv[1]
        echo "Error: First parameter contains other special characters"
        return 1
    end

    if test (count $argv) -eq 2
        if string match -qr '[/\\\\\'"]' -- $argv[2]
            echo "Error: Second parameter contains quotes or slashes"
            return 1
        end
        if string match -qr '[^a-zA-Z0-9_.-]' -- $argv[2]
            echo "Error: Second parameter contains other special characters"
            return 1
        end
    end

    set -l conda_bin_path "$HOME/miniconda3/bin/$argv[1]"
    if not test -f "$conda_bin_path"; or not test -x "$conda_bin_path"
        echo "Error: Executable '$argv[1]' not found in ~/miniconda3/bin/"
        return 1
    end

    set -l target_name $argv[1]
    if test (count $argv) -eq 2
        set target_name $argv[2]
    end

    mkdir -p "$HOME/.local/bin"
    ln -sf "$conda_bin_path" "$HOME/.local/bin/$target_name"
    echo "Successfully linked $conda_bin_path to $HOME/.local/bin/$target_name"
end

function sf --description "rg+fzf search, open in vim at line"
    set -l FILE (rg --column --no-heading -e "$argv[1]" -g "$argv[2]" 2>/dev/null | fzf -d':' --reverse --no-sort \
        --preview 'bat --style=full --color=always --highlight-line {2} {1}' \
        --preview-window '~3:+{2}+3/2,right:50%' \
        --bind 'ctrl-y:preview-up,ctrl-e:preview-down' \
        --bind 'ctrl-b:preview-page-up,ctrl-f:preview-page-down' \
        --bind 'ctrl-u:preview-half-page-up,ctrl-d:preview-half-page-down' \
        --bind 'shift-up:preview-top,shift-down:preview-bottom' \
        --bind 'alt-up:half-page-up,alt-down:half-page-down' \
        --bind 'ctrl-]:execute(tmux split-window -h "vim +{2} {1}")' \
        --bind 'ctrl-x:execute(tmux split-window -v "vim +{2} {1}")' \
        | awk -F: '{print $1,"+"$2}')
    if test -n "$FILE"
        vim $FILE
    end
end

# tm: attach/create tmux and a 4-pane monitor window
function tm --description "tmux + monitor window (btop/htop/nvitop/gpustat)"
    if test -z "$TMUX"
        if tmux has-session 2>/dev/null
            tmux attach-session
        else
            tmux new-session
        end
    end
    if tmux list-windows | grep -q "monitor"
        tmux select-window -t monitor
    else
        tmux new-window -t 0 -n monitor
        tmux split-window -h
        tmux select-pane -t 0
        tmux split-window -v
        tmux select-pane -t 1
        tmux split-window -v
        tmux select-pane -t 1
        tmux resize-pane -y 66%
        tmux select-pane -t 3
        tmux resize-pane -y 66%
        tmux select-pane -t 1
        tmux send-keys "btop" C-m
        tmux select-pane -t 2
        tmux send-keys "htop" C-m
        tmux select-pane -t 3
        tmux send-keys "nvitop" C-m
        tmux select-pane -t 4
        tmux send-keys "watch gpustat -f" C-m
    end
end

# ts: attach/create tmux and a 2-pane monitor window
function ts --description "tmux + monsimp window (btop/htop)"
    if test -z "$TMUX"
        if tmux has-session 2>/dev/null
            tmux attach-session
        else
            tmux new-session
        end
    end

    if tmux list-windows | grep -q "monsimp"
        tmux select-window -t monsimp
    else
        tmux new-window -t 0 -n monsimp
        tmux split-window -v
        tmux select-pane -t 1
        tmux resize-pane -y 66%
        tmux select-pane -t 1
        tmux send-keys "btop" C-m
        tmux select-pane -t 2
        tmux send-keys "htop" C-m
    end
end

# ln bat and graphic card order
if test -f /usr/bin/batcat; and not test -f $HOME/.local/bin/bat
    mkdir -p $HOME/.local/bin
    ln -sf /usr/bin/batcat $HOME/.local/bin/bat
else if test -f /usr/local/bin/batcat; and not test -f $HOME/.local/bin/bat
    mkdir -p $HOME/.local/bin
    ln -sf /usr/local/bin/batcat $HOME/.local/bin/bat
end
set -gx CUDA_DEVICE_ORDER PCI_BUS_ID

# link the latest qoder to ~/.local/bin
function ln_qoder --description "link latest qoder remote-cli"
    set -l base "$HOME/.qoder-server"
    if not test -d "$base"
        echo "Error: $base directory not found"
        return 1
    end
    set -l latest_dir (ls -td "$base/bin"/*/ 2>/dev/null | head -n 1)
    if test -z "$latest_dir"
        echo "Error: No directories found in $base"
        return 1
    end
    set -l tool_path "$latest_dir/bin/remote-cli/qoder"
    if not test -f "$tool_path"
        echo "Error: qoder not found at $tool_path"
        return 1
    end
    mkdir -p "$HOME/.local/bin"
    ln -sf "$tool_path" "$HOME/.local/bin/qoder"
    echo "Successfully linked: $tool_path -> $HOME/.local/bin/qoder"
    echo "Latest qoder directory: $(basename "$latest_dir")"
end

# link the latest vscode-server code to ~/.local/bin
function ln_code --description "link latest vscode-server remote-cli"
    set -l base "$HOME/.vscode-server/cli/servers"
    if not test -d "$base"
        echo "Error: $base directory not found"
        return 1
    end
    set -l latest_dir (ls -td "$base"/*/ 2>/dev/null | head -n 1)
    if test -z "$latest_dir"
        echo "Error: No directories found in $base"
        return 1
    end
    set -l tool_path "$latest_dir/server/bin/remote-cli/code"
    if not test -f "$tool_path"
        echo "Error: code not found at $tool_path"
        return 1
    end
    mkdir -p "$HOME/.local/bin"
    ln -sf "$tool_path" "$HOME/.local/bin/code"
    echo "Successfully linked: $tool_path -> $HOME/.local/bin/code"
    echo "Latest vscode directory: $(basename "$latest_dir")"
end

# link the latest cursor-server cursor to ~/.local/bin
function ln_cursor --description "link latest cursor-server remote-cli"
    set -l base "$HOME/.cursor-server/bin"
    if not test -d "$base"
        echo "Error: $base directory not found"
        return 1
    end
    set -l latest_dir (ls -td "$base"/*/ 2>/dev/null | grep -v multi | head -n 1)
    if test -z "$latest_dir"
        echo "Error: No directories found in $base"
        return 1
    end
    set -l tool_path "$latest_dir/bin/remote-cli/cursor"
    if not test -f "$tool_path"
        echo "Error: cursor not found at $tool_path"
        return 1
    end
    mkdir -p "$HOME/.local/bin"
    ln -sf "$tool_path" "$HOME/.local/bin/cursor"
    echo "Successfully linked: $tool_path -> $HOME/.local/bin/cursor"
    echo "Latest cursor directory: $(basename "$latest_dir")"
end

# link the latest positron-server positron to ~/.local/bin
function ln_positron --description "link latest positron-server remote-cli"
    set -l base "$HOME/.positron-server/bin"
    if not test -d "$base"
        echo "Error: $base directory not found"
        return 1
    end
    set -l latest_dir (ls -td "$base"/*/ 2>/dev/null | head -n 1)
    if test -z "$latest_dir"
        echo "Error: No directories found in $base"
        return 1
    end
    set -l tool_path "$latest_dir/bin/remote-cli/positron"
    if not test -f "$tool_path"
        echo "Error: positron not found at $tool_path"
        return 1
    end
    mkdir -p "$HOME/.local/bin"
    ln -sf "$tool_path" "$HOME/.local/bin/positron"
    echo "Successfully linked: $tool_path -> $HOME/.local/bin/positron"
    echo "Latest positron directory: $(basename "$latest_dir")"
end

# link the latest windsurf-server windsurf to ~/.local/bin
function ln_windsurf --description "link latest windsurf-server remote-cli"
    set -l base "$HOME/.windsurf-server/bin"
    if not test -d "$base"
        echo "Error: $base directory not found"
        return 1
    end
    set -l latest_dir (ls -td "$base"/*/ 2>/dev/null | head -n 1)
    if test -z "$latest_dir"
        echo "Error: No directories found in $base"
        return 1
    end
    set -l tool_path "$latest_dir/bin/remote-cli/windsurf"
    if not test -f "$tool_path"
        echo "Error: windsurf not found at $tool_path"
        return 1
    end
    mkdir -p "$HOME/.local/bin"
    ln -sf "$tool_path" "$HOME/.local/bin/windsurf"
    echo "Successfully linked: $tool_path -> $HOME/.local/bin/windsurf"
    echo "Latest windsurf directory: $(basename "$latest_dir")"
end

# link the latest trae-server trae to ~/.local/bin
function ln_trae --description "link latest trae remote-cli"
    set -l base "$HOME/.trae-server/bin"
    if not test -d "$base"
        echo "Error: $base directory not found"
        return 1
    end
    set -l latest_dir (ls -td "$base"/*/ 2>/dev/null | head -n 1)
    if test -z "$latest_dir"
        echo "Error: No directories found in $base"
        return 1
    end
    set -l tool_path "$latest_dir/bin/remote-cli/trae"
    if not test -f "$tool_path"
        echo "Error: trae not found at $tool_path"
        return 1
    end
    mkdir -p "$HOME/.local/bin"
    ln -sf "$tool_path" "$HOME/.local/bin/trae"
    echo "Successfully linked: $tool_path -> $HOME/.local/bin/trae"
    echo "Latest trae directory: $(basename "$latest_dir")"
end

# link the latest trae-cn-server trae to ~/.local/bin/trae-cn
function ln_trae_cn --description "link latest trae-cn remote-cli"
    set -l base "$HOME/.trae-cn-server/bin"
    if not test -d "$base"
        echo "Error: $base directory not found"
        return 1
    end
    set -l latest_dir (ls -td "$base"/*/ 2>/dev/null | head -n 1)
    if test -z "$latest_dir"
        echo "Error: No directories found in $base"
        return 1
    end
    set -l tool_path "$latest_dir/bin/remote-cli/trae"
    if not test -f "$tool_path"
        echo "Error: trae not found at $tool_path"
        return 1
    end
    mkdir -p "$HOME/.local/bin"
    ln -sf "$tool_path" "$HOME/.local/bin/trae-cn"
    echo "Successfully linked: $tool_path -> $HOME/.local/bin/trae-cn"
    echo "Latest trae-cn directory: $(basename "$latest_dir")"
end

# link all available CLI tools
function ln_all_clis --description "link all available IDE remote-cli tools"
    echo "=== Linking all available CLI tools ==="
    echo ""

    if test -d "$HOME/.qoder-server"
        echo "[ qoder ]"; ln_qoder; echo ""
    end
    if test -d "$HOME/.vscode-server"
        echo "[ code ]"; ln_code; echo ""
    end
    if test -d "$HOME/.cursor-server"
        echo "[ cursor ]"; ln_cursor; echo ""
    end
    if test -d "$HOME/.positron-server"
        echo "[ positron ]"; ln_positron; echo ""
    end
    if test -d "$HOME/.windsurf-server"
        echo "[ windsurf ]"; ln_windsurf; echo ""
    end
    if test -d "$HOME/.trae-server"
        echo "[ trae ]"; ln_trae; echo ""
    end
    if test -d "$HOME/.trae-cn-server"
        echo "[ trae-cn ]"; ln_trae_cn; echo ""
    end

    echo "=== All available CLI tools linked ==="
end
