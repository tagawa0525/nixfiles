---
type: ADR
status: accepted
date: 2026-12-10
requires: []
supersedes: []
superseded-by:
issues: []
description: nix-rebuild は、ビルドの前に /etc/nix/machines のビルダーの SSH の口に届くかを確かめ、どれにも届かなければ --local と同じく手元でビルドする
---

# ADR-0085: リモートのビルダーに届かないとき、nix-rebuild は手元でビルドする

## 背景

ラップトップ（t14g4、x1ng1）は、ビルドをすべて r995 に投げる設定になっている。`max-jobs = 0` で、リモートのビルダーは
r995 だけ（`modules/nix-distributed-builds/client.nix`）。そのため r995 が落ちていると、ビルドの要るものは何も作れない。

2026-12-10 に r995 が落ちていた間、t14g4 で `nix-rebuild update` を実行すると、全ホストの検証ビルドが
「Failed to find a machine for remote build!」を繰り返し、「local builds are disabled (max-jobs = 0)」で失敗した。
lock は元に戻り、更新できなかった。毎朝 06:30 の自動更新（`modules/nix-auto-update.nix`）も、同じ理由で失敗する。

手で `--local` を付ければ手元でビルドできる。ただ、これは計算ノードが時間を計るジョブを実行している間に、その時間を
乱さないための逃げ道として作ったもの。r995 が落ちたことに気づいて付けるのは人の仕事で、自動更新では付けられない。

## 検討した案

- 案 A: `nix-rebuild.sh` が、ビルドの前に `/etc/nix/machines` に並ぶビルダーの SSH の口へ TCP でつなげるかを、短い
  タイムアウトで確かめる。どれにも届かなければ、`--local` と同じ扱い（`NIX_CONFIG` の `builders =` と `max-jobs = auto`、
  switch は sudoers の 2 つ目の行）にして、そのことを表示する
- 案 B: ラップトップの `max-jobs` を `0` から `auto` に戻す。r995 に届かなければ、nix が手元でビルドする
- 案 C: 今のまま、手で `--local` を付ける
- 案 A の確かめ方の別案: `nix store ping --store ssh-ng://nix-ssh@r995` で、認証までを確かめる

## 決定と理由

案 A を採る。

- 案 B は、r995 が動いているときも手元にジョブを割り振る。ラップトップでのビルドは遅く熱いので r995 に寄せる、という
  `max-jobs = 0` の理由（`client.nix` のコメント）と合わない
- 案 C は、自動更新が r995 の停止の間ずっと失敗し続ける。人が気づくまで更新が止まる
- `nix store ping` は、nix-daemon（root）の鍵 `/root/.ssh/nix-remote-builder` を使うので、利用者の権限で実行する
  `nix-rebuild.sh` からは同じ条件で確かめられない。TCP の接続は鍵が要らず、落ちている、Tailscale から外れている、名前を
  引けない、のどれも捉える。認証の失敗は捉えないが、それは設定の誤りで、手元に切り替えて隠すものではない
- ビルダーを書いた設定は `/etc/nix/machines` を読む（ホストの名前を `nix-rebuild.sh` に重ねて書かない）。ファイルが
  無いか空のホスト（r995 自身）は、確かめない
- 1 回の失敗では切り替えず、5 秒の間をおいて 3 回まで確かめる。復帰の直後に毎朝の自動更新が走ると、Tailscale がまだ
  つながっていない。1 回で決めると、r995 が動いているのに全ホストの検証ビルドを手元で実行する（ローカルの `/code-review`
  の指摘。最初の版は 1 回で決めていた）
- 届くかだけを見る。Slurm で時間を計るジョブが走っている間に投げないかは、今までどおり人が `--local` で決める

### 帰結

- r995 が落ちている間も、`update`（検証ビルドを含む）と `rebuild` が手元で通る。時間はかかり、ラップトップは熱くなる
- 届くときは、確認はほぼすぐ終わる。r995 が落ちているときは、手元に切り替えるまでに約 25 秒かかる（5 秒の接続の待ちを 3 回と、その間の 5 秒を 2 回。t14g4 で 2026-12-10 に測った 25.0 秒）

### 確認

`modules/home/parts/tests/nix-rebuild-update-branch.sh` が、届かないビルダーだけのときは手元でビルドし、届くビルダーが
あるとき、最初の確認の後に届くようになったとき、ビルダーが無いときは置き場を変えないことを確かめる。
