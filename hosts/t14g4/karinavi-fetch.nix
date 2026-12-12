# =============================================================================
# Lineage Classic の狩りNAVI の定期の取得
# =============================================================================
# 公式サイトの狩りNAVI（マップの区画ごとの討伐数とプレイヤーの集計）は、直近 24 時間の
# 集計だけを公開していて、取り逃した期間は後から取れない。1 日 1 回、lc-re の
# official_fetch.py --karinavi-only で取り、期間ごとのフォルダに残す。lc-lc の
# hunt-sim の狩場の種類の割合と湧きの密度の材料にする。
# r995 が止まっている間の代わりに、t14g4 で動かす（lc-re の
# scripts/common/sync/karinavi/ は r995 用の同じ内容の unit）。
# =============================================================================
{ pkgs, ... }:

let
  karinavi-fetch = pkgs.writeShellApplication {
    name = "karinavi-fetch";
    runtimeInputs = [
      pkgs.git
      pkgs.openssh
      pkgs.python3
    ];
    text = ''
      repo="$HOME/github/lc-re"
      # main の修正を取り込んでから実行する。取得は標準ライブラリだけを使う
      git -C "$repo" pull --quiet --ff-only
      python3 "$repo/scripts/common/static/official_fetch.py" --karinavi-only \
        --out "$HOME/ncsoft/web-cache/official"
    '';
  };
in
{
  # ログインしていない間もユーザーの timer を動かす
  users.users.tagawa.linger = true;

  home-manager.users.tagawa.systemd.user = {
    services.karinavi-fetch = {
      Unit = {
        Description = "Fetch the Lineage Classic karinavi 24h snapshot";
        Wants = [ "network-online.target" ];
        After = [ "network-online.target" ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${karinavi-fetch}/bin/karinavi-fetch";
      };
    };
    timers.karinavi-fetch = {
      Unit.Description = "Fetch the Lineage Classic karinavi 24h snapshot daily";
      Timer = {
        # 集計は毎時 0 分までの 24 時間を、その時の 25 分ごろに作り直す。40 分に取ると、
        # その日の 5:00 までの 24 時間になる
        OnCalendar = "*-*-* 05:40:00";
        # ノート PC で止まっていた間の分を、起動後に 1 回実行する（その時の 24 時間なので、
        # 前後の期間と重なりうる）
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
