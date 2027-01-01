#!/usr/bin/env bash

# bin/update-aur のユニットテスト (yay・curl を fake に差し替え、NW 不要)。
#
# 担保したいのは:
#   * 前回適用時に記録したメンテナと今のメンテナが同じで、PKGBUILD/.SRCINFO の差分がバージョン更新だけなら自動で更新する。
#     取得元 URL は、数字とコミットハッシュを除いて前回と同じとき (ホスト・パスが同じ) だけバージョン更新とみなす。
#   * それ以外 (記録なし・メンテナ変更・orphan・install スクリプト追加・取得元ドメイン変更・
#     depends 追加・他ファイル変更) は自動更新せず、手動確認に回し、update-aur --report を案内する。
#   * --report は手動確認に回った件の判定材料と差分を出すだけで、yay -S しない。
#   * --apply は yay -S が成功したときだけ、今のメンテナを記録する。
#   * --local は、ダウンロード先にある、入っている版より新しい配布ファイルを AUR の PKGBUILD の source と同じ名前の形で探し、
#     ビルドキャッシュの PKGBUILD の写しを pkgver だけ上げて、そのファイルで makepkg -i する。
#     ビルドキャッシュは書き換えない。名前の形が違うファイルと、新しくないファイルは使わない。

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

contains() { grep -qF -- "$2" <<<"$1" && echo 1 || echo 0; }

# yay: -Qua で FAKE_PKG の更新を 1 件出し、-S は引数を記録する。
write_fake_bins() {
  fakebin="${tmproot}/bin"
  mkdir -p "${fakebin}"
  cat >"${fakebin}/yay" <<'FAKE'
#!/usr/bin/env bash
[[ $1 == -Qua ]] && echo "$FAKE_PKG ${FAKE_INSTALLED:-1.0-1} -> 9.0-1" && exit 0
echo "$*" >>"$FAKE_YAY_LOG"
[[ -z $FAKE_YAY_FAIL ]]
FAKE
  cat >"${fakebin}/curl" <<'FAKE'
#!/usr/bin/env bash
printf '{"results":[{"Name":"%s","PackageBase":"%s","Maintainer":"%s","NumVotes":1}]}\n' "$FAKE_PKG" "$FAKE_PKG" "$FAKE_MAINTAINER"
FAKE
  cat >"${fakebin}/pacman" <<'FAKE'
#!/usr/bin/env bash
if [[ $1 == -U ]]; then
  echo "$*" >>"$FAKE_PACMAN_LOG"
  [[ -z $FAKE_PACMAN_FAIL ]]
  exit
fi
[[ $1 == -Q && -n $FAKE_INSTALLED ]] && echo "$2 $FAKE_INSTALLED"
FAKE
  cat >"${fakebin}/makepkg" <<'FAKE'
#!/usr/bin/env bash
ver=$(sed -n 's/^pkgver=//p' PKGBUILD)
if [[ $1 == --packagelist ]]; then
  printf '/pkgs/%s-%s-1-x86_64.pkg.tar.zst\n' google-chrome "$ver" google-chrome-extra "$ver"
  exit 0
fi
{
  echo "args: $*"
  grep -E '^(pkgver|pkgrel)=' PKGBUILD
  ls
} >>"$FAKE_MAKEPKG_LOG"
[[ -z $FAKE_MAKEPKG_FAIL ]]
FAKE
  cat >"${fakebin}/sudo" <<'FAKE'
#!/usr/bin/env bash
exec "$@"
FAKE
  cat >"${fakebin}/fzf" <<'FAKE'
#!/usr/bin/env bash
head -1
FAKE
  chmod +x "${fakebin}/yay" "${fakebin}/curl" "${fakebin}/pacman" "${fakebin}/makepkg" "${fakebin}/sudo" "${fakebin}/fzf"
}

git_q() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=master "$@" >/dev/null 2>&1; }

pkgbuild() {
  cat <<EOF
pkgname=google-chrome
pkgver=$1
pkgrel=1
source_x86_64=("https://dl.google.com/linux/google-chrome-stable_\${pkgver}-1_amd64.deb")
sha512sums_x86_64=('$2')
EOF
}

srcinfo() {
  printf 'pkgbase = google-chrome\n\tpkgver = %s\n\tpkgrel = 1\n\tsource_x86_64 = https://%s/google-chrome-stable_%s-1_amd64.deb\n\tsha512sums_x86_64 = %s\n\npkgname = google-chrome\n' \
    "$1" "${3:-dl.google.com/linux}" "$1" "$2"
}

# AUR 側 (origin) に 1.0 を置き、yay のキャッシュとして clone する。
# キャッシュには前回適用時のメンテナとして ${recorded} を記録する (空なら記録しない)。
setup_repo() {
  local extra=$1 base_extra=${2:-:} origin="${tmproot}/origin" cache="${tmproot}/cache/google-chrome"
  rm -rf "${origin}" "${tmproot}/cache"
  mkdir -p "${origin}"
  git_q init "${origin}"
  pkgbuild 1.0 aaaa >"${origin}/PKGBUILD"
  srcinfo 1.0 aaaa >"${origin}/.SRCINFO"
  (cd "${origin}" && eval "${base_extra}")
  git_q -C "${origin}" add -A
  git_q -C "${origin}" commit -m 1.0
  git_q clone "${origin}" "${cache}"
  [[ -n ${recorded} ]] && git -C "${cache}" config update-aur.maintainer "${recorded}"
  push_version 2.0 "${extra}"
  fetched_ago $((30 * 86400))
}

push_version() {
  local origin="${tmproot}/origin"
  pkgbuild "$1" bbbb >"${origin}/PKGBUILD"
  srcinfo "$1" bbbb >"${origin}/.SRCINFO"
  (cd "${origin}" && eval "${2:-:}")
  git_q -C "${origin}" add -A
  git_q -C "${origin}" commit -m "$1"
}

# 今の origin を、$1 秒前に取得したことにする (reflog の時刻は GIT_COMMITTER_DATE で決まる)。
fetched_ago() {
  GIT_COMMITTER_DATE="@$(($(date +%s) - $1)) +0000" git_q -C "${tmproot}/cache/google-chrome" fetch origin
}

run() {
  local pkg=$1 maintainer=$2
  shift 2
  [[ $# -eq 0 ]] && set -- -e
  local log="${tmproot}/yay.log"
  : >"${log}"
  : >"${log}.makepkg"
  : >"${log}.pacman"
  status=0
  out=$(
    PATH="${fakebin}:${bin_dir}:/usr/bin" FAKE_PKG="${pkg}" FAKE_MAINTAINER="${maintainer}" \
      FAKE_YAY_LOG="${log}" FAKE_MAKEPKG_LOG="${log}.makepkg" FAKE_PACMAN_LOG="${log}.pacman" \
      UPDATE_AUR_CACHE="${tmproot}/cache" "${bin_dir}/update-aur" "$@" 2>&1
  ) || status=$?
  yay_log=$(cat "${log}")
  makepkg_log=$(cat "${log}.makepkg")
  pacman_log=$(cat "${log}.pacman")
}

recorded_maintainer() { git -C "${tmproot}/cache/google-chrome" config --get update-aur.maintainer; }

test_updated() {
  local desc=$1 extra=$2 base_extra=${3:-:}
  setup_repo "${extra}" "${base_extra}"
  run google-chrome gromit
  check "${desc}: 手動確認に出さない" 0 "$(contains "${out}" "manual:")"
  check "${desc}: 入れる" "$(pacman_args 2.0)" "${pacman_log}"
}

pacman_args() { echo "-U --noconfirm /pkgs/google-chrome-$1-1-x86_64.pkg.tar.zst"; }

test_announces_itself() {
  setup_repo ":"
  run google-chrome gromit
  check "AUR の確認を始めたことを出す" 1 "$(contains "${out}" "Checking AUR updates")"
}

test_no_build_cache() {
  setup_repo ":"
  rm -rf "${tmproot}/cache"
  run google-chrome gromit
  check "ビルドキャッシュなし: 手動確認に出す" 1 "$(contains "${out}" "manual: google-chrome (no build cache")"
  check "ビルドキャッシュなし: git のエラーを出さない" 0 "$(contains "${out}" "fatal:")"
}

cache_head_version() { sed -n 's/^pkgver=//p' "${tmproot}/cache/google-chrome/PKGBUILD"; }

test_recent_update_waits() {
  setup_repo ":"
  rm -rf "${tmproot}/cache/google-chrome/.git/logs/refs/remotes"
  git_q -C "${tmproot}/cache/google-chrome" update-ref -d refs/remotes/origin/master
  fetched_ago $((3 * 86400 - 60))
  run google-chrome gromit
  check "取得から 3 日未満の版だけ: 何も入れない" "" "${yay_log}${makepkg_log}${pacman_log}"
  check "取得から 3 日未満の版だけ: wait に出す" 1 "$(contains "${out}" "wait: google-chrome")"
  check "取得から 3 日未満の版だけ: 手動確認に出さない" 0 "$(contains "${out}" "manual:")"
  check "取得から 3 日未満の版だけ: キャッシュの HEAD を動かさない" 1.0 "$(cache_head_version)"
  check "取得から 3 日未満の版だけ: 成功で終わる" 0 "${status}"
}

test_newest_aged_version_is_installed() {
  setup_repo ":"
  push_version 3.0
  fetched_ago $((3 * 86400))
  push_version 4.0
  fetched_ago $((3 * 86400 - 60))
  push_version 5.0
  run google-chrome gromit
  check "最新版が 3 日未満: 3 日経った版のうち一番新しい版だけを入れる" "$(pacman_args 3.0)" "${pacman_log}"
  check "最新版が 3 日未満: 選んだ版の PKGBUILD をビルドする" 1 "$(contains "${makepkg_log}" "pkgver=3.0")"
  check "最新版が 3 日未満: チェックサムを照らす" 0 "$(contains "${makepkg_log}" "skip")"
  check "最新版が 3 日未満: 入れた版を出す" 1 "$(contains "${out}" "auto: google-chrome 1.0-1 => 3.0-1")"
  check "最新版が 3 日未満: キャッシュの HEAD を入れた版に合わせる" 3.0 "$(cache_head_version)"
}

test_aged_version_is_installed_before_manual_latest() {
  setup_repo ":"
  push_version 3.0 "echo 'install=evil.install' >>PKGBUILD"
  run google-chrome gromit
  check "最新版だけが手動確認の差分: 3 日経った版を入れる" "$(pacman_args 2.0)" "${pacman_log}"
}

test_withdrawn_version_is_skipped() {
  setup_repo ":"
  push_version 3.0
  fetched_ago $((20 * 86400))
  git_q -C "${tmproot}/origin" reset --hard HEAD~1
  push_version 4.0
  run google-chrome gromit
  check "上流が取り消した版は飛ばし、その前の版を入れる" "$(pacman_args 2.0)" "${pacman_log}"
}

test_reverted_version_is_skipped() {
  setup_repo ":"
  push_version 3.0
  fetched_ago $((20 * 86400))
  push_version 2.5
  run google-chrome gromit
  check "古い版へ戻す commit で取り消された版は飛ばし、その前の版を入れる" "$(pacman_args 2.0)" "${pacman_log}"
}

test_epoch_is_compared() {
  local epoch="printf '\\tepoch = 1\\n' >>.SRCINFO"
  setup_repo "${epoch}" "${epoch}"
  FAKE_INSTALLED=1:1.0-1 run google-chrome gromit
  check "epoch を版の比較に含める" "$(pacman_args 2.0)" "${pacman_log}"
}

test_head_not_installed_is_manual() {
  setup_repo ":"
  git_q -C "${tmproot}/cache/google-chrome" merge --ff-only origin/master
  push_version 3.0
  fetched_ago $((20 * 86400))
  run google-chrome gromit
  check "前回ビルドした版を入れていない: 何も入れない" "" "${makepkg_log}${pacman_log}"
  check "前回ビルドした版を入れていない: 手動確認に出す" 1 "$(contains "${out}" "manual: google-chrome (last build was not installed)")"
}

test_install_failure() {
  setup_repo ":"
  FAKE_PACMAN_FAIL=1 run google-chrome gromit
  check "pacman の失敗: 失敗で終わる" 1 "${status}"
  check "pacman の失敗: HEAD を動かさない" 1.0 "$(cache_head_version)"
}

test_not_newer_version_waits() {
  setup_repo ":"
  push_version 3.0
  FAKE_INSTALLED=2.0-1 run google-chrome gromit
  check "3 日経った版が入っている版と同じ: 何も入れない" "" "${makepkg_log}${pacman_log}"
  check "3 日経った版が入っている版と同じ: wait に出す" 1 "$(contains "${out}" "wait: google-chrome")"
}

test_build_failure() {
  setup_repo ":"
  FAKE_MAKEPKG_FAIL=1 run google-chrome gromit
  check "ビルド失敗: 入れない" "" "${pacman_log}"
  check "ビルド失敗: 失敗で終わる" 1 "${status}"
  check "ビルド失敗: 先に最新版の差分を読むコマンドを案内する" 1 "$(contains "${out}" "google-chrome diff HEAD origin/master")"
  check "ビルド失敗: 最新版を入れるコマンドを案内する" 1 "$(contains "${out}" "update-aur --apply google-chrome")"
  check "ビルド失敗: 次回も差分を比べられるよう HEAD を動かさない" 1.0 "$(cache_head_version)"
}

test_dry_run() {
  setup_repo ":"
  run google-chrome gromit ""
  check "dry-run: 入れる版を出す" 1 "$(contains "${out}" "auto: google-chrome 1.0-1 => 2.0-1")"
  check "dry-run: 何も入れない" "" "${yay_log}${makepkg_log}${pacman_log}"
}

test_min_age_is_configurable() {
  setup_repo ":"
  push_version 3.0
  UPDATE_AUR_MIN_AGE_DAYS=0 run google-chrome gromit
  check "待機 0 日の設定: 取得した直後の版を入れる" "$(pacman_args 3.0)" "${pacman_log}"
}

test_recent_manual_stays_manual() {
  setup_repo "echo 'install=evil.install' >>PKGBUILD"
  UPDATE_AUR_MIN_AGE_DAYS=60 run google-chrome gromit
  check "3 日経った版が無くても手動確認の件は manual に出す" 1 "$(contains "${out}" "manual: google-chrome")"
  check "3 日経った版が無くても手動確認の件は wait に出さない" 0 "$(contains "${out}" "wait:")"
}

test_report_lists_waiting() {
  setup_repo ":"
  UPDATE_AUR_MIN_AGE_DAYS=60 run google-chrome gromit --report
  check "--report: 待ち中の件を wait に出す" 1 "$(contains "${out}" "wait: google-chrome")"
  check "--report: 待ち中の件を auto に出さない" 0 "$(contains "${out}" "auto:")"
}

test_apply_ignores_min_age() {
  setup_repo ":"
  UPDATE_AUR_MIN_AGE_DAYS=60 run google-chrome gromit --apply google-chrome
  check "--apply: 取得した直後でも yay -S する" 1 "$(contains "${yay_log}" "google-chrome")"
}

test_rejected() {
  local desc=$1 extra=$2 pkg=${3:-google-chrome} maintainer=${4:-gromit} base_extra=${5:-:} recorded=${6-gromit}
  setup_repo "${extra}" "${base_extra}"
  run "${pkg}" "${maintainer}"
  check "${desc}: 何も入れない" "" "${yay_log}${makepkg_log}${pacman_log}"
  check "${desc}: 手動確認に出す" 1 "$(contains "${out}" "manual: ${pkg}")"
  check "${desc}: 判定材料を出すコマンドを案内する" 1 "$(contains "${out}" "update-aur --report")"
}

test_report() {
  setup_repo "echo 'install=evil.install' >>PKGBUILD"
  run google-chrome gromit --report
  check "--report: yay -S しない" "" "${yay_log}"
  check "--report: パッケージの見出しを出す" 1 "$(contains "${out}" "=== google-chrome")"
  check "--report: 注意点を出す" 1 "$(contains "${out}" "! install script (runs as root)")"
  check "--report: 差分本体を出す" 1 "$(contains "${out}" "+install=evil.install")"
}

test_apply_records_maintainer() {
  local recorded=
  setup_repo ":"
  run google-chrome gromit --apply google-chrome
  check "--apply: yay -S する" 1 "$(contains "${yay_log}" "-S --noconfirm --answerdiff None --answerclean None google-chrome")"
  check "--apply: 成功したらメンテナを記録する" gromit "$(recorded_maintainer)"
}

test_apply_failure_does_not_record() {
  local recorded=
  setup_repo ":"
  FAKE_YAY_FAIL=1 run google-chrome gromit --apply google-chrome
  check "--apply: yay -S が失敗したら記録しない" "" "$(recorded_maintainer)"
}

# yay のキャッシュに foo-bin 1.0 を置く。source は版を含む .deb と、版を含まない補助ファイル。
# ダウンロード先は空にして作り直す。
setup_local() {
  local cache="${tmproot}/cache/foo-bin"
  downloads="${tmproot}/downloads"
  rm -rf "${tmproot}/cache" "${downloads}"
  mkdir -p "${cache}" "${downloads}"
  git_q init "${cache}"
  printf 'pkgname=foo-bin\npkgver=1.0\npkgrel=3\n_commit=1111111abc\n' >"${cache}/PKGBUILD"
  printf 'pkgbase = foo-bin\n\tpkgver = 1.0\n\tpkgrel = 3\n\tsource = foo_1.0_amd64.deb::https://dl.example.com/1111111abc/foo_1.0_amd64.deb\n\tsource = foo.sh\n\npkgname = foo-bin\n' >"${cache}/.SRCINFO"
  echo launcher >"${cache}/foo.sh"
  git_q -C "${cache}" add -A
  git_q -C "${cache}" commit -m 1.0
}

# update-aur --local を実行し、出力を ${out}、終了コードを ${status}、fake の makepkg が見た物を ${makepkg_log} へ。
run_local() {
  local log="${tmproot}/makepkg.log"
  : >"${log}"
  status=0
  out=$(
    PATH="${fakebin}:${bin_dir}:/usr/bin" FAKE_INSTALLED="${installed-1.0-3}" FAKE_MAKEPKG_LOG="${log}" \
      UPDATE_AUR_CACHE="${tmproot}/cache" UPDATE_AUR_DOWNLOADS="${downloads}" "${bin_dir}/update-aur" --local 2>&1
  ) || status=$?
  makepkg_log=$(cat "${log}")
}

test_local_builds_from_downloaded_file() {
  setup_local
  echo new >"${downloads}/foo_2.0_amd64.deb"
  run_local
  check "--local: 成功する" 0 "${status}"
  check "--local: チェックサムを照らさずにビルドして入れる" 1 "$(contains "${makepkg_log}" "args: -fi --skipchecksums")"
  check "--local: pkgver をファイル名の版にする" 1 "$(contains "${makepkg_log}" "pkgver=2.0")"
  check "--local: pkgrel を 1 に戻す" 1 "$(contains "${makepkg_log}" "pkgrel=1")"
  check "--local: 落としたファイルを source の名前で置く" 1 "$(contains "${makepkg_log}" "foo_2.0_amd64.deb")"
  check "--local: 版を含まない source も写す" 1 "$(contains "${makepkg_log}" "foo.sh")"
  check "--local: 使うファイルを出す" 1 "$(contains "${out}" "${downloads}/foo_2.0_amd64.deb")"
  check "--local: 使うファイルの sha256 を出す" 1 "$(contains "${out}" "$(sha256sum "${downloads}/foo_2.0_amd64.deb" | cut -d' ' -f1)")"
  check "--local: ビルドキャッシュの PKGBUILD を書き換えない" "" "$(git -C "${tmproot}/cache/foo-bin" status --porcelain)"
}

test_local_rejected() {
  local desc=$1 file=$2 installed=${3-1.0-3}
  setup_local
  echo x >"${downloads}/${file}"
  run_local
  check "--local: ${desc}: makepkg しない" "" "${makepkg_log}"
  check "--local: ${desc}: 失敗で終わる" 1 "${status}"
  check "--local: ${desc}: 探した場所を出す" 1 "$(contains "${out}" "${downloads}")"
}

test_local_picks_one_of_many() {
  setup_local
  echo a >"${downloads}/foo_2.0_amd64.deb"
  echo b >"${downloads}/foo_10.0_amd64.deb"
  run_local
  check "--local: 候補が複数なら新しい版を先頭にして選ばせる" 1 "$(contains "${makepkg_log}" "pkgver=10.0")"
  check "--local: 選ばなかった候補は使わない" 0 "$(contains "${makepkg_log}" "pkgver=2.0")"
}

main() {
  tmproot=$(mktemp -d)
  trap 'rm -rf "${tmproot}"' EXIT
  pass=0
  fail=0
  recorded=gromit
  write_fake_bins

  test_updated "バージョン更新だけ" ":"
  test_updated "コミットハッシュの更新だけ" \
    "echo _commit=2222222def >>PKGBUILD; srcinfo 2.0 bbbb dl.google.com/2222222def >.SRCINFO" \
    "echo _commit=1111111abc >>PKGBUILD; srcinfo 1.0 aaaa dl.google.com/1111111abc >.SRCINFO"
  test_updated "provides の版だけの更新" \
    "printf '\tprovides = chrome=2.0\n' >>.SRCINFO" "printf '\tprovides = chrome=1.0\n' >>.SRCINFO"
  test_updated "1 行に並んだチェックサムの更新だけ" \
    "echo \"sha256sums_aarch64=('bbbb' 'dddd')\" >>PKGBUILD" "echo \"sha256sums_aarch64=('aaaa' 'cccc')\" >>PKGBUILD"
  test_announces_itself
  test_no_build_cache
  test_recent_update_waits
  test_newest_aged_version_is_installed
  test_aged_version_is_installed_before_manual_latest
  test_withdrawn_version_is_skipped
  test_reverted_version_is_skipped
  test_epoch_is_compared
  test_head_not_installed_is_manual
  test_install_failure
  test_not_newer_version_waits
  test_build_failure
  test_dry_run
  test_min_age_is_configurable
  test_recent_manual_stays_manual
  test_report_lists_waiting
  test_apply_ignores_min_age
  test_rejected "メンテナの記録なし" ":" google-chrome gromit "" ""
  test_rejected "メンテナ変更" ":" google-chrome attacker
  test_rejected "orphan" ":" google-chrome - ":" -
  test_rejected "install スクリプト追加" "echo 'install=evil.install' >>PKGBUILD"
  test_rejected "build 手順の変更" "echo 'package() { curl x | sh; }' >>PKGBUILD"
  test_rejected "++ で始まる行の追加" "echo '++ || curl x' >>PKGBUILD"
  test_rejected "NUL を含む行の追加" "printf 'install=evil.install # \\0\\n' >>PKGBUILD"
  test_rejected "取得元ドメイン変更" "srcinfo 2.0 bbbb evil.example.com >.SRCINFO"
  test_rejected "同じホストで取得元パス変更" "srcinfo 2.0 bbbb dl.google.com/evil >.SRCINFO"
  test_rejected "depends 追加" "printf '\tdepends = evil-bin\n' >>.SRCINFO"
  test_rejected "provides の名前変更" "printf '\tprovides = evil=2.0\n' >>.SRCINFO" google-chrome gromit "printf '\tprovides = chrome=1.0\n' >>.SRCINFO"
  test_rejected "他ファイル変更" "echo x >evil.sh"
  test_rejected "_commit をハッシュ以外へ変更" "echo '_commit=\$(curl x)' >>PKGBUILD" google-chrome gromit "echo _commit=1111111abc >>PKGBUILD"
  test_report
  test_apply_records_maintainer
  test_apply_failure_does_not_record
  test_local_builds_from_downloaded_file
  test_local_rejected "入っている版と同じ" foo_1.0_amd64.deb
  test_local_rejected "入っている版より古い" foo_1.0_amd64.deb 3.0-1
  test_local_rejected "source と名前の形が違う" foo-2.0.x86_64.rpm
  test_local_rejected "版が版番号の形でない" "foo_2.0;x_amd64.deb"
  test_local_rejected "入っていないパッケージ" foo_2.0_amd64.deb ""
  test_local_picks_one_of_many

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
