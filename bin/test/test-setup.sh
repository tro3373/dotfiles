#!/usr/bin/env bash

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) && readonly script_dir
bin_dir=$(cd "${script_dir}/.." && pwd) && readonly bin_dir

check() {
  local desc="$1" expected="$2" actual="$3"
  if [[ ${expected} != "${actual}" ]]; then
    fail=$((fail + 1))
    printf 'FAIL - %s\n  expected: %q\n  actual:   %q\n' "${desc}" "${expected}" "${actual}"
    return
  fi
  pass=$((pass + 1))
  printf 'ok   - %s\n' "${desc}"
}

install_fakes() {
  mkdir -p "${fake_bin}" "${FAKE_NIX_BIN}"
  echo "export PATH=\"${FAKE_NIX_BIN}:\$PATH\"" >"${FAKE_NIX_SH}"
  cat >"${fake_bin}/os" <<'EOF'
#!/usr/bin/env bash
echo "${FAKE_OS:-arch}"
EOF
  cat >"${fake_bin}/curl" <<'EOF'
#!/usr/bin/env bash
echo installer >>"${FAKE_LOG}"
cat <<SCRIPT
mkdir -p "\$HOME/.nix-profile/etc/profile.d"
cp "${FAKE_NIX_SH}" "\$HOME/.nix-profile/etc/profile.d/nix.sh"
SCRIPT
EOF
  cat >"${FAKE_NIX_BIN}/nix" <<'EOF'
#!/usr/bin/env bash
echo "nix $1" >>"${FAKE_LOG}"
[[ $1 == run ]] || exit 0
mkdir -p "$HOME/bin"
touch "$HOME/bin/home-manager"
chmod +x "$HOME/bin/home-manager"
EOF
  chmod +x "${fake_bin}"/* "${FAKE_NIX_BIN}"/*
}

reset_home() {
  rm -rf "${fake_home}" && mkdir -p "${fake_home}"
  : >"${FAKE_LOG}"
}

place_nix_sh() {
  mkdir -p "${fake_home}/.nix-profile/etc/profile.d"
  cp "${FAKE_NIX_SH}" "${fake_home}/.nix-profile/etc/profile.d/nix.sh"
}

run_setup() {
  status=0
  HOME="${fake_home}" PATH="${extra_path:+${extra_path}:}${base_path}" "${setup_bin:-${bin_dir}/setup}" -e "$@" >"${tmproot}/out" 2>&1 || status=$?
}

ran() { paste -sd, "${FAKE_LOG}"; }

test_fresh() {
  reset_home
  run_setup home-manager
  check "nix が無ければ入れてから bootstrap する" "0 installer,nix run" "${status} $(ran)"
}

test_installed_off_path() {
  reset_home
  place_nix_sh
  run_setup home-manager
  check "nix.sh があれば installer を走らせずに bootstrap する" "0 nix run" "${status} $(ran)"

  reset_home
  place_nix_sh
  run_setup nix
  check "nix.sh があれば nix の installer を走らせない" "0 " "${status} $(ran)"
}

test_on_path() {
  reset_home
  extra_path="${FAKE_NIX_BIN}" run_setup nix
  check "nix が PATH にあれば installer を走らせない" "0 " "${status} $(ran)"
}

test_nix_sh_without_nix() {
  reset_home
  mkdir -p "${fake_home}/.nix-profile/etc/profile.d"
  : >"${fake_home}/.nix-profile/etc/profile.d/nix.sh"
  run_setup home-manager
  check "nix.sh が nix を PATH に載せなければ失敗で終わる" "1 " "${status} $(ran)"
}

test_nix_then_home_manager() {
  reset_home
  run_setup nix home-manager
  check "nix の後に並べた home-manager は同じ実行で bootstrap する" "0 installer,nix run" "${status} $(ran)"
}

install_fake_ghq() {
  printf '#!/usr/bin/env bash\n' >"${fake_bin}/ghq"
  chmod +x "${fake_bin}/ghq"
}

ghq_links() {
  local owner_dir="${fake_home}/ghq/github.com/tro3373"
  printf '%s,%s' "$(readlink "${owner_dir}/dotfiles")" "$(readlink "${owner_dir}/dotfiles-worktree")"
}

dir_entries() { find "$1" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort | paste -sd,; }

test_ghq_links_dot() {
  install_fake_ghq

  reset_home
  mkdir -p "${fake_home}/.dot" "${fake_home}/.dot-worktree"
  run_setup ghq
  check "ghq の下に ~/.dot と ~/.dot-worktree への symlink を張る" \
    "0 ${fake_home}/.dot,${fake_home}/.dot-worktree" "${status} $(ghq_links)"

  run_setup ghq
  check "2 回目の setup で symlink を張り直さず、link 先の中にも作らない" \
    "0 ${fake_home}/.dot,${fake_home}/.dot-worktree [][]" \
    "${status} $(ghq_links) [$(dir_entries "${fake_home}/.dot")][$(dir_entries "${fake_home}/.dot-worktree")]"
}

test_ghq_adds_roots_once() {
  reset_home
  run_setup ghq
  run_setup ghq
  check "ghq の root を ~/.gitconfig に 1 回だけ足す" \
    "0 1" "${status} $(grep -c 'root = ~/ghq' "${fake_home}/.gitconfig")"
}

test_ghq_keeps_existing_checkout() {
  reset_home
  local owner_dir="${fake_home}/ghq/github.com/tro3373"
  mkdir -p "${owner_dir}/dotfiles/unreadable"
  touch "${owner_dir}/dotfiles/kept"
  chmod 000 "${owner_dir}/dotfiles/unreadable"
  run_setup ghq
  chmod 700 "${owner_dir}/dotfiles/unreadable"
  check "ghq の下に実体の checkout があれば、中にも隣にも何も作らない" \
    "0 [dotfiles][kept,unreadable] 1" \
    "${status} [$(dir_entries "${owner_dir}")][$(dir_entries "${owner_dir}/dotfiles")] $(grep -c '^\[ghq\]' "${fake_home}/.gitconfig")"
}

test_ghq_keeps_unreadable_dir() {
  reset_home
  local owner_dir="${fake_home}/ghq/github.com/tro3373"
  mkdir -p "${owner_dir}/dotfiles-worktree/unreadable"
  chmod 000 "${owner_dir}/dotfiles-worktree/unreadable"
  run_setup ghq
  chmod 700 "${owner_dir}/dotfiles-worktree/unreadable"
  check "読めないディレクトリを含む既存の物の中に symlink を作らない" \
    "0 [unreadable]" "${status} [$(dir_entries "${owner_dir}/dotfiles-worktree")]"
}

test_nvim_links_lua() {
  printf '#!/usr/bin/env bash\n' >"${fake_bin}/nvim"
  chmod +x "${fake_bin}/nvim"
  local dst="${fake_home}/.config/nvim" src
  src=$(cd "${bin_dir}/../apps/nvim/nvim" && pwd)
  local expected="0 init.lua,lua ${src}/init.lua ${src}/lua"

  reset_home
  run_setup nvim
  check "nvim の lua 設定へ symlink を張る" "${expected}" \
    "${status} $(dir_entries "${dst}") $(readlink "${dst}/init.lua") $(readlink "${dst}/lua")"

  run_setup nvim
  check "2 回目の setup でも nvim の symlink は変わらない" "${expected}" \
    "${status} $(dir_entries "${dst}") $(readlink "${dst}/init.lua") $(readlink "${dst}/lua")"

  reset_home
  mkdir -p "${dst}"
  ln -s "${fake_home}/.vimrc" "${dst}/init.vim"
  run_setup nvim
  check "旧設定の init.vim が残っていれば外して lua 設定にする" "${expected}" \
    "${status} $(dir_entries "${dst}") $(readlink "${dst}/init.lua") $(readlink "${dst}/lua")"
}

install_fake_fastfetch() {
  mkdir -p "${ff_dir}/bin"
  printf '#!/bin/sh\necho FF\n' >"${ff_dir}/bin/fastfetch"
  chmod +x "${ff_dir}/bin/fastfetch"
}

gen_fastfetch_profile() {
  ff_n=$((ff_n + 1))
  local profile="${ff_dir}/fastfetch-${ff_n}.sh"
  # shellcheck source=/dev/null
  (source "${bin_dir}/../apps/fastfetch/config" && cat_fastfetch_shell) |
    sed "s#/tmp/fastfetched#${ff_dir}/flag-${ff_n}#g" >"${profile}"
  printf '%s' "${profile}"
}

source_profile_twice() {
  local tmux="$1" path="$2" after="$3"
  shift 3
  local profile
  profile=$(gen_fastfetch_profile)
  env -u TMUX ${tmux:+"TMUX=${tmux}"} PATH="${path}" \
    "$@" -c ". '${profile}'; . '${profile}'; ${after}" 2>&1 </dev/null |
    grep -v -e 'job control' -e 'terminal process group' | paste -sd,
}

test_fastfetch_profile() {
  local ff_dir="${tmproot}/fastfetch" ff_n=0
  install_fake_fastfetch
  local with_ff="${ff_dir}/bin:/usr/bin:/bin" no_ff="${ff_dir}/empty"
  local bash_i=(/usr/bin/bash --norc --noprofile -i)
  check "login 時の fastfetch: interactive でない shell では出さない" \
    "end" "$(source_profile_twice "" "${with_ff}" 'echo end' bash --norc --noprofile)"
  check "login 時の fastfetch: tmux の外では読むたびに出す" \
    "FF,FF,end" "$(source_profile_twice "" "${with_ff}" 'echo end' "${bash_i[@]}")"
  check "login 時の fastfetch: tmux の中では 1 回だけ出す" \
    "FF,end" "$(source_profile_twice x "${with_ff}" 'echo end' "${bash_i[@]}")"
  check "login 時の fastfetch: fastfetch が無ければ何も出さない" \
    "end" "$(source_profile_twice "" "${no_ff}" 'echo end' "${bash_i[@]}")"
  check "login 時の fastfetch: zsh で 2 回読んでも error を出さない" \
    "FF,FF,end" "$(source_profile_twice "" "${with_ff}" 'echo end' zsh -f -i)"
  check "login 時の fastfetch: 読んだ shell に関数も readonly 変数も残さない" \
    "FF,FF,end" "$(source_profile_twice "" "${with_ff}" 'declare -F; declare -pr | grep fastfetched; echo end' "${bash_i[@]}")"
}

install_fake_installer() {
  local name="$1" rc="$2"
  # shellcheck disable=SC2016
  printf '#!/usr/bin/env bash\necho %s >>"${FAKE_LOG}"\nexit %d\n' "${name}" "${rc}" >"${fake_bin}/${name}"
  chmod +x "${fake_bin}/${name}"
}

test_os_install_failure() {
  install_fake_installer gh 1
  install_fake_installer rustnet 0

  reset_home
  install_fake_installer yay 1
  run_setup -f rustnet
  check "OS 別の導入が失敗したら、共通の導入へ進まずに失敗で終わる" "1 yay" "${status} $(ran)"

  reset_home
  install_fake_installer yay 0
  run_setup -f rustnet
  check "OS 別の導入が成功したら、共通の導入を走らせない" "0 yay" "${status} $(ran)"
}

install_fake_sudo() {
  # shellcheck disable=SC2016
  printf '#!/usr/bin/env bash\necho "$*" >>"${FAKE_LOG}"\nexit %d\n' "$1" >"${fake_bin}/sudo"
  chmod +x "${fake_bin}/sudo"
}

test_go_install() {
  install_fake_installer go 0
  install_fake_sudo 0
  reset_home
  FAKE_OS=redhat run_setup -f go
  check "go: redhat では yum で golang を入れる" "0 yum install -y golang" "${status} $(ran)"

  reset_home
  FAKE_OS=debian run_setup -f go
  check "go: debian では apt で golang を入れる" "0 apt install -y golang" "${status} $(ran)"

  install_fake_sudo 1
  install_fake_installer snap 0
  reset_home
  run_setup -f go
  check "go: arch で導入に失敗したら setup も失敗で終わる" "1 snap install go --classic" "${status} $(ran)"
}

install_fake_wsl() {
  mkdir -p "$1"
  cat >"$1/grep" <<'EOF'
#!/usr/bin/env bash
[[ "$*" == "-qi microsoft /proc/version" ]] && exit 0
exec /usr/bin/grep "$@"
EOF
  chmod +x "$1/grep"
}

test_wsl_ubuntu_runs_os_hook_only() {
  local wsl_bin="${tmproot}/wsl-bin"
  install_fake_wsl "${wsl_bin}"
  install_fake_installer ctags 0
  install_fake_sudo 0
  reset_home
  mkdir -p "${fake_home}/win-user"
  WINHOME="${fake_home}/win-user" FAKE_OS=ubuntu extra_path="${wsl_bin}" run_setup -f ctags
  check "WSL の ubuntu では ubuntu の導入だけを走らせ、共通の導入へ進まない" \
    "0 apt install -y exuberant-ctags" "${status} $(ran)"
}

broken_configs() {
  local config
  for config in "${bin_dir}"/../apps/*/config; do
    bash -n "${config}" 2>/dev/null || basename "$(dirname "${config}")"
  done
}

test_configs_parse() {
  check "どの app の config も構文エラーなしで読める" "" "$(broken_configs | paste -sd,)"
}

test_7z_unsupported_ubuntu() {
  install_fake_sudo 0
  install_fake_installer wget 0
  printf '#!/usr/bin/env bash\necho 22.04\n' >"${fake_bin}/lsb_release"
  chmod +x "${fake_bin}/lsb_release"

  reset_home
  FAKE_OS=ubuntu run_setup -f 7z
  check "7z: 16.04 でない ubuntu では何も実行しない" "0 " "${status} $(ran)"
}

dot_path_of() {
  # shellcheck disable=SC2016
  USER="$1" PATH="${base_path}" bash -c 'source "$1" "" "$USER" >/dev/null && echo "$DOT_PATH"' _ "${bin_dir}/lib/setup/funcs"
}

log_messages() { sed -E 's/\x1b\[[0-9;]*m//g; s/^[0-9-]+ [0-9:]+ +//'; }

copy_sd_files() {
  local ras_dir="${bin_dir}/lib/bootstrap/arch/ras" file
  mkdir -p "$1"
  # shellcheck disable=SC2016
  bash -c '
    script_dir=$1
    source <(sed -n "/^readonly send_files=(/,/^)/p" "$1/create_sd")
    printf "%s\n" "${send_files[@]}"
  ' _ "${ras_dir}" | while read -r file; do
    [[ ! -e ${file} ]] && continue
    cp "${file}" "$1/"
  done
}

test_funcs_on_sd_card() {
  local sd_dir="${tmproot}/sd card"
  copy_sd_files "${sd_dir}"
  local out sd_status=0
  # shellcheck disable=SC2016
  out=$(PATH=/usr/bin:/bin bash -c '
    source "$1/funcs" arch archuser >/dev/null 2>&1
    source "$1/funcs_arch"
    log "a b" 2>&1
    exe false x 2>&1
  ' _ "${sd_dir}" | log_messages | paste -sd,) || sd_status=$?
  check "SD カードへ送るファイルだけで共通関数を読めて、ログも出る" "0 a b,false x" "${sd_status} ${out}"
}

test_open_stdin() {
  reset_sandbox
  put_installing_app app-leaf
  local setup_status=0
  HOME="${fake_home}" PATH="${base_path}" python3 -c '
import socket, subprocess, sys
ours, theirs = socket.socketpair()
sys.exit(subprocess.run(sys.argv[1:], stdin=theirs, timeout=20).returncode)
  ' "${sandbox}/bin/setup" -e app-leaf >/dev/null 2>&1 || setup_status=$?
  check "stdin が閉じない socket でも、入力を待たずに終わる" "0" "${setup_status}"
}

with_funcs() {
  # shellcheck disable=SC2016
  PATH="${base_path}" bash -c '
    source "$1" "" "$USER" >/dev/null
    dry_run=0
    _backup_root=$2/bkup
    cd "$2"
    source /dev/stdin
  ' _ "${bin_dir}/lib/setup/funcs" "$1"
}

test_make_link_with_backup() {
  # shellcheck disable=SC2016
  local dir="${tmproot}/"'links $(touch pwned) "q"'
  mkdir -p "${dir}/src" "${dir}/other"
  ln -s "${dir}/src/" "${dir}/same"
  ln -s "${dir}/other" "${dir}/different"
  echo old >"${dir}/file"
  local link_status=0
  with_funcs "${dir}" >/dev/null 2>&1 <<'EOF' || link_status=$?
make_lnk_with_bkup "$PWD/src" "$PWD/new"
make_lnk_with_bkup "$PWD/src" "$PWD/same"
make_lnk_with_bkup "$PWD/src" "$PWD/different"
make_lnk_with_bkup "$PWD/src" "$PWD/file"
EOF
  check "symlink: 無ければ張り、同じ先なら残し、違う先とファイルは張り直す" \
    "0 ${dir}/src|${dir}/src/|${dir}/src|${dir}/src" \
    "${link_status} $(readlink "${dir}/new")|$(readlink "${dir}/same")|$(readlink "${dir}/different")|$(readlink "${dir}/file")"
  check "symlink: 退避するのは、違う先への symlink とファイルだけ" "different,file" \
    "$(dir_entries "${dir}/bkup" | tr , '\n' | sed 's/^[0-9.]*_//' | sort | paste -sd,)"
  check "symlink: パスの中のコマンド置換を実行しない" "" "$(find "${tmproot}" -name pwned)"
}

test_exe_argv() {
  local out
  # shellcheck disable=SC2016
  out=$(with_funcs "${tmproot}" 2>&1 <<'EOF'
exe_argv printf '[%s]' 'a  b' '$HOME' '*' "it's" ''
exe_argv export KEPT='x y'
printf '%s\n' "${KEPT}"
EOF
  )
  check "exe_argv: 引数を渡されたまま実行し、export は今の shell に残る" "[a  b][\$HOME][*][it's][]x y" "${out}"

  # shellcheck disable=SC2016
  out=$(with_funcs "${tmproot}" 2>&1 <<'EOF'
dry_run=1
exe_argv touch 'a b' '$x' 'c\nd' plain
EOF
  )
  out=$(log_messages <<<"${out}")
  # shellcheck disable=SC2016
  check "exe_argv: dry-run では、貼ってそのまま打てる形で表示する" 'touch a\ b \$x c\\nd plain' "${out}"
}

test_dry_run_without_log() {
  with_funcs "${tmproot}" >/dev/null 2>&1 <<'EOF'
set +e
dry_run=1
ink() { return 1; }
exe 'touch dry-run-exe'
exe_argv touch dry-run-exe-argv
EOF
  check "dry-run でログを出せなくても、コマンドを実行しない" "" "$(find "${tmproot}" -name 'dry-run-exe*')"
}

test_bootstrap_user() {
  local out
  out=$(with_funcs "${tmproot}" 2>/dev/null <<'EOF'
source "$_setup_lib_dir/funcs_arch"
sudo() {
  [[ $1 == test ]] && return 1
  [[ $3 == tee ]] && printf '%s <= %s\n' "$*" "$(cat)" >&3
  return 0
}
env() { printf '%s <= %s\n' "$*" "$(cat)" >&3; }
chmod() { :; }
exec 3>&1
setup_sudoers nobody-here
setup_user_authorized_keys nobody-here 'ssh-ed25519 KEY me@pc'
EOF
  )
  check "bootstrap: visudo に追記する行を、tee に公開鍵を渡す" \
    "EDITOR=tee -a visudo <= nobody-here ALL=(ALL) NOPASSWD: ALL"$'\n'"-u nobody-here tee /home/nobody-here/.ssh/authorized_keys <= ssh-ed25519 KEY me@pc" "${out}"
}

test_setup_dot_splits_args() {
  local out
  out=$(with_funcs "${tmproot}" 2>&1 <<'EOF'
sudo() {
  [[ $3 == git ]] && return
  printf 'sudo %s %s %s' "${@:1:3}"
  printf ' <%s>' "${@:4}"
}
setup_dot nobody-here '-m -e'
EOF
  )
  check "setup_dot: 1 つにまとめて渡した setup の引数を分ける" \
    "sudo -u nobody-here /home/nobody-here/.dot/bin/setup <-m> <-e>" "${out}"
}

test_dot_path() {
  local home_base=/home me
  [[ $(uname) == "Darwin" ]] && home_base=/Users
  me=$(id -un)

  check "一般ユーザーの DOT_PATH はホームの .dot" "${home_base}/alice/.dot" "$(dot_path_of alice)"
  check "root の DOT_PATH は root のホームの .dot" ~root/.dot "$(dot_path_of root)"
  check "USER が空なら実行ユーザーの DOT_PATH になる" "$(dot_path_of "${me}")" "$(dot_path_of "")"
}

git_ssl_config() { git config --file "${fake_home}/.gitconfig" --get-regexp '^http\..*sslverify$' | paste -sd,; }

test_git_keeps_ssl_verification() {
  reset_home
  run_setup git
  check "git: 新しい HOME では http.sslverify を設定しない" "0 " "${status} $(git_ssl_config)"

  reset_home
  git config --file "${fake_home}/.gitconfig" http.sslverify false
  git config --file "${fake_home}/.gitconfig" http.https://self-signed.example.sslverify false
  run_setup git
  check "git: 全体の false を true に直し、URL ごとの設定は残す" \
    "0 http.sslverify true,http.https://self-signed.example.sslverify false" "${status} $(git_ssl_config)"

  reset_home
  git config --file "${fake_home}/.gitconfig" http.sslverify true
  run_setup git
  check "git: 全体の true は残す" "0 http.sslverify true" "${status} $(git_ssl_config)"

  reset_home
  git config --file "${fake_home}/.gitconfig" http.sslverify true
  git config --file "${fake_home}/.gitconfig" --add http.sslverify 0
  run_setup git
  check "git: true の後に false があっても、true の 1 つにする" "0 http.sslverify true" "${status} $(git_ssl_config)"
}

test_code_on_mac_uses_bundled_cli() {
  install_fake_installer brew 0
  install_fake_installer code 0
  # shellcheck disable=SC2016
  local shell_line='[[ $TERM_PROGRAM == "vscode" ]] && . "$("/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code" --locate-shell-integration-path zsh)"'

  reset_home
  FAKE_OS=mac run_setup code
  check "code: mac では ~/bin に code を張らず、VS Code 付属の CLI で shell integration を読む" \
    "0 [] ${shell_line}" "${status} [$(dir_entries "${fake_home}/bin")] $(cat "${fake_home}/.works.zsh")"

  reset_home
  mkdir -p "${fake_home}/bin"
  ln -s "${fake_home}/.dot/apps/code/code" "${fake_home}/bin/code"
  # shellcheck disable=SC2016
  printf '%s\n' 'export KEPT=1' '[[ $TERM_PROGRAM == "vscode" ]] && . "$(/bin/code --locate-shell-integration-path zsh)"' >"${fake_home}/.works.zsh"
  FAKE_OS=mac run_setup code
  check "code: mac に残った Linux 用の symlink と行を外し、ほかの行は残す" \
    "0 [] export KEPT=1,${shell_line}" "${status} [$(dir_entries "${fake_home}/bin")] $(paste -sd, "${fake_home}/.works.zsh")"
}

default_app_list() {
  PATH="${base_path}" bash -c '
    source "$1" "" "$USER" >/dev/null
    default_apps | tr " " "\n"
  ' _ "${bin_dir}/lib/setup/funcs"
}

trans_app_list() {
  PATH="${base_path}" bash -c '
    source "$1" "" "$USER" >/dev/null
    source "$2" >/dev/null
    load_update_arg_apps
    printf "%s\n" "${args[@]}"
  ' _ "${bin_dir}/lib/setup/funcs" "$1"
}

missing_apps() {
  local apps app
  apps=$("$@") || return 1
  [[ -z ${apps} ]] && return 1
  while read -r app; do
    if [[ ! -d ${bin_dir}/../apps/${app} ]]; then
      echo "${app}"
    fi
  done <<<"${apps}"
}

check_listed_apps_exist() {
  local name="$1" missing list_status=0
  shift
  missing=$(missing_apps "$@") || list_status=$?
  check "${name} の app の一覧を読めて、どれも apps/ にある" "0 " "${list_status} ${missing}"
}

test_listed_apps_exist() {
  local trans
  check_listed_apps_exist "既定" default_app_list
  for trans in "${bin_dir}"/lib/setup/trans/*; do
    check_listed_apps_exist "trans/$(basename "${trans}")" trans_app_list "${trans}"
  done
}

reset_sandbox() {
  reset_home
  rm -rf "${sandbox}"
  mkdir -p "${sandbox}/bin" "${sandbox}/apps"
  cp -R "${bin_dir}/setup" "${bin_dir}/lib" "${sandbox}/bin/"
}

put_app() {
  mkdir -p "${sandbox}/apps/$1"
  {
    # shellcheck disable=SC2016
    echo 'step() { echo "$1" >>"${FAKE_LOG}"; }'
    cat
  } >"${sandbox}/apps/$1/config"
}

put_installing_app() {
  put_app "$1" <<EOF
is_installed() { [[ -e "\$HOME/$1.installed" ]]; }
install_depends() { echo ${2:-}; }
install_common() {
  step $1
  touch "\$HOME/$1.installed"
}
EOF
}

put_failing_app() {
  put_app "$1" <<EOF
is_installed() { false; }
install_arch() {
  step $1-1
  exe false
  step $1-2
}
EOF
}

run_sandbox() { setup_bin="${sandbox}/bin/setup" run_setup "$@"; }

not_completed() { sed 's/\x1b\[[0-9;]*m//g' "${tmproot}/out" | sed -n 's/^.*  - //p' | paste -sd,; }

test_undefined_hooks() {
  local wsl_bin="${tmproot}/wsl-bin"
  install_fake_wsl "${wsl_bin}"
  install_fake_installer yay 0
  mkdir -p "${tmproot}/win-user"

  reset_sandbox
  put_app mac-only <<'EOF'
is_installed() { false; }
install_mac() { step mac; }
setting_common() { step setting; }
EOF
  run_sandbox mac-only
  check "書いていない OS では未対応になり、OS 標準の導入も設定も走らせない" "0 " "${status} $(ran)"

  mkdir -p "${sandbox}/apps/no-config"
  run_sandbox no-config
  check "config が無い app は未対応になる" "0 " "${status} $(ran)"

  put_app arch-and-common <<'EOF'
is_installed() { [[ -e "$HOME/done" ]]; }
install_common() { step common; touch "$HOME/done"; }
install_arch() { step arch; touch "$HOME/done"; }
EOF
  run_sandbox arch-and-common
  check "OS 別の hook があれば、共通の hook を走らせない" "0 arch" "${status} $(ran)"

  reset_home
  FAKE_OS=ubuntu run_sandbox arch-and-common
  check "OS 別の hook が無い OS では、共通の hook を走らせる" "0 common" "${status} $(ran)"

  reset_home
  WINHOME="${tmproot}/win-user" extra_path="${wsl_bin}" run_sandbox arch-and-common
  check "WSL 用の hook が無ければ、ディストリビューションの hook を走らせる" "0 arch" "${status} $(ran)"

  put_app arch-not-wsl <<'EOF'
is_installed() { false; }
install_wsl() { not_supported; }
install_arch() { step arch; }
setting_common() { step setting; }
EOF
  reset_home
  WINHOME="${tmproot}/win-user" extra_path="${wsl_bin}" run_sandbox arch-not-wsl
  check "WSL 用の hook が未対応なら、ディストリビューションの hook も設定も走らせない" "0 " "${status} $(ran)"
}

test_depends_of_depends() {
  reset_sandbox
  put_installing_app app-top app-mid
  put_installing_app app-mid app-leaf
  put_installing_app app-leaf
  run_sandbox app-top
  check "依存の依存まで、依存される側から順に入れる" "0 app-leaf,app-mid,app-top" "${status} $(ran)"

  reset_sandbox
  put_installing_app app-top app-leaf
  put_installing_app app-leaf
  run_sandbox app-top app-leaf app-top
  check "依存と引数に同じ app があっても 1 回だけ処理する" "0 app-leaf,app-top" "${status} $(ran)"
}

test_depends_already_on_path() {
  reset_sandbox
  put_installing_app app-top git
  put_app git <<<'setting_common() { step git-setting; }'
  run_sandbox app-top
  check "依存のコマンドが PATH にあれば、依存の app を処理しない" "0 app-top" "${status} $(ran)"

  reset_sandbox
  put_installing_app app-top git
  put_app git <<<'setting_common() { step git-setting; }'
  run_sandbox app-top git
  check "PATH にある依存も、引数にあれば先に処理する" "0 git-setting,app-top" "${status} $(ran)"

  reset_sandbox
  put_installing_app app-top app-leaf
  put_installing_app app-leaf
  touch "${fake_home}/app-top.installed"
  run_sandbox app-top
  check "導入済みの app の導入時の依存は入れない" "0 " "${status} $(ran)"
}

test_setting_depends_keep_later_settings() {
  reset_sandbox
  put_app first <<'EOF'
is_installed() { true; }
setting_depends() { echo app-leaf; }
setting_common() { step first-setting; }
EOF
  put_app second <<'EOF'
is_installed() { true; }
setting_common() { step second-setting; }
EOF
  put_installing_app app-leaf
  run_sandbox first second
  check "設定に依存を持つ app の後でも、次の導入済み app の設定が走る" \
    "0 app-leaf,first-setting,second-setting" "${status} $(ran)"
}

test_continue_after_failure() {
  reset_sandbox
  put_failing_app broken
  put_installing_app child broken
  put_installing_app grandchild child
  put_installing_app other
  run_sandbox grandchild other
  check "失敗した app は残りの手順を止め、依存する app を飛ばし、他の app は入れる" \
    "1 broken-1,other" "${status} $(ran)"
  check "最後に、失敗した app と飛ばした app を一覧で出す" \
    "broken: failed,child: skipped (depends on broken),grandchild: skipped (depends on child)" "$(not_completed)"

  reset_sandbox
  put_app broken <<'EOF'
is_installed() { true; }
setting_arch() {
  step broken-1
  exe false
  step broken-2
}
setting_common() { step broken-common; }
EOF
  put_installing_app other
  run_sandbox broken other
  check "OS 別の設定が失敗したら、共通の設定へ進まずに次の app へ進む" \
    "1 broken-1,other broken: failed" "${status} $(ran) $(not_completed)"
}

test_not_found_after_install() {
  reset_sandbox
  put_app silent <<'EOF'
is_installed() { false; }
install_common() { step silent; }
setting_common() { step silent-setting; }
EOF
  put_installing_app child silent
  put_installing_app other
  run_sandbox child other no-such-app
  check "導入が成功で終わっても見つからない app は失敗にし、依存する app を飛ばす" \
    "1 silent,other" "${status} $(ran)"
  check "見つからない app と、存在しない app 名も一覧に出す" \
    "no-such-app: no such app,silent: failed,child: skipped (depends on silent)" "$(not_completed)"
}

test_force_installs_depends() {
  reset_sandbox
  put_installing_app app-top app-leaf
  put_installing_app app-leaf
  touch "${fake_home}/app-top.installed"
  run_sandbox -f app-top
  check "-f なら導入済みの app の依存も入れる" "0 app-leaf,app-top" "${status} $(ran)"
}

test_interrupt_stops_all() {
  reset_sandbox
  put_app interrupted <<'EOF'
is_installed() { true; }
setting_common() {
  kill -INT $$
  exit 1
}
EOF
  put_installing_app other
  # background で始まった test は SIGINT を無視する設定を受け継ぎ、bash はそれを trap で戻せない
  local wrapper="${sandbox}/setup-with-sigint"
  printf '#!/usr/bin/env bash\nexec env --default-signal=INT "%s" "$@"\n' "${sandbox}/bin/setup" >"${wrapper}"
  chmod +x "${wrapper}"
  setup_bin="${wrapper}" run_setup interrupted other
  check "Ctrl-C を受けたら、次の app へ進まずに終わる" "130 " "${status} $(ran)"
}

test_circular_depends() {
  reset_sandbox
  put_installing_app a b
  put_installing_app b a
  put_installing_app other
  run_sandbox other a
  check "依存が循環していたら、何も入れずに経路を出して失敗する" \
    "1  1" "${status} $(ran) $(grep -c 'circular dependency: a => b => a' "${tmproot}/out")"
}

test_app_isolation() {
  reset_sandbox
  put_app first <<'EOF'
readonly shared=first
helper() { :; }
is_installed() { true; }
setting_common() {
  export EXPORTED="a b"
  cd /
}
EOF
  put_app second <<'EOF'
readonly shared=second
is_installed() { true; }
setting_common() { step "${shared} [${EXPORTED}] [$(type -t helper)] [${PWD##/}]"; }
EOF
  local dot_path
  dot_path=$(dot_path_of "$(id -un)")
  put_app broken <<'EOF'
is_installed() { true; }
setting_common() {
  export EXPORTED=broken
  exe false
}
EOF
  run_sandbox first broken second
  check "app の変数・関数・cwd は次の app に残らず、成功した app が export した環境変数だけ残る" \
    "1 second [a b] [] [${dot_path##/}]" "${status} $(ran)"
}

test_tran_keeps_requested_apps() {
  reset_sandbox
  put_installing_app listed
  put_installing_app requested
  cat >"${sandbox}/bin/lib/setup/trans/faketran" <<'EOF'
load_update_arg_apps() { args=(listed); }
post_setup() { echo post >>"${FAKE_LOG}"; }
EOF
  run_sandbox faketran requested
  check "trans と一緒に渡した app も入れる" "0 listed,requested,post" "${status} $(ran)"

  put_failing_app listed
  : >"${FAKE_LOG}"
  run_sandbox faketran
  check "app が失敗しても trans の post_setup は走る" "1 listed-1,post" "${status} $(ran)"

  put_installing_app listed
  echo 'post_setup() { exe false; }' >>"${sandbox}/bin/lib/setup/trans/faketran"
  run_sandbox faketran
  check "trans の post_setup の失敗も一覧に出す" "1 post_setup: failed" "${status} $(not_completed)"
}

test_github_updates_tag_checkout() {
  reset_sandbox
  local origin="${tmproot}/origin.git"
  git init -q "${origin}"
  git -C "${origin}" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
  git -C "${origin}" tag v1
  put_app cloned <<EOF
is_installed() { true; }
setting_arch() {
  github "${origin}"
  step "\$(git branch --show-current)"
}
EOF
  run_sandbox cloned
  run_sandbox cloned
  check "github: tag を checkout した clone があっても、もう一度流せる" "0 v1,v1" "${status} $(ran)"
}

main() {
  local pass=0 fail=0 status=0
  local tmproot
  tmproot=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '${tmproot}'" EXIT
  local fake_bin="${tmproot}/bin" fake_home="${tmproot}/home dir" sandbox="${tmproot}/sandbox"
  local base_path="${fake_bin}:${bin_dir}:/usr/bin:/bin"
  # lint-ignore: uppercase 偽の curl と nix へ渡す環境変数
  export FAKE_LOG="${tmproot}/log" FAKE_NIX_BIN="${tmproot}/nix-bin" FAKE_NIX_SH="${tmproot}/nix.sh"
  install_fakes

  test_fresh
  test_installed_off_path
  test_on_path
  test_nix_sh_without_nix
  test_nix_then_home_manager
  test_ghq_links_dot
  test_ghq_adds_roots_once
  test_ghq_keeps_existing_checkout
  test_ghq_keeps_unreadable_dir
  test_nvim_links_lua
  test_fastfetch_profile
  test_os_install_failure
  test_go_install
  test_wsl_ubuntu_runs_os_hook_only
  test_configs_parse
  test_7z_unsupported_ubuntu
  test_open_stdin
  test_make_link_with_backup
  test_exe_argv
  test_dry_run_without_log
  test_bootstrap_user
  test_setup_dot_splits_args
  test_dot_path
  test_funcs_on_sd_card
  test_git_keeps_ssl_verification
  test_code_on_mac_uses_bundled_cli
  test_listed_apps_exist
  test_undefined_hooks
  test_depends_of_depends
  test_depends_already_on_path
  test_setting_depends_keep_later_settings
  test_continue_after_failure
  test_not_found_after_install
  test_force_installs_depends
  test_interrupt_stops_all
  test_circular_depends
  test_app_isolation
  test_tran_keeps_requested_apps
  test_github_updates_tag_checkout

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
