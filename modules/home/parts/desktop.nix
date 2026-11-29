# =============================================================================
# デスクトップ環境の設定
# =============================================================================
# COSMIC DE, XDG, fcitx5, mimeApps, virt-manager などデスクトップ関連の設定
# =============================================================================

{
  pkgs,
  osConfig,
  lib,
  qmpo,
  ...
}:
let
  # ===========================================================================
  # handlr-regex: Rust製の「より良い xdg-utils」
  # ===========================================================================
  # xdg-open/xdg-mime 相当を1バイナリで提供するフォーク（活発にメンテ）。
  # MIME関連付けは標準の $XDG_CONFIG_HOME/mimeapps.list を読むため、
  # 下記 xdg.mimeApps の設定（chrome/neovide/qmpo 等）をそのまま流用できる。
  handlr = pkgs.handlr-regex;

  # xdg-open シム: アプリ（やシェル）が `xdg-open` を呼ぶと handlr に委譲する。
  # ~/.nix-profile/bin が /run/current-system/sw/bin より PATH 前段にあるため、
  # 本家 xdg-utils の xdg-open を上書きできる。Perl版 xdg-open を実質バイパス。
  xdg-open-handlr = pkgs.writeShellScriptBin "xdg-open" ''
    exec ${handlr}/bin/handlr open "$@"
  '';

  # システム側で fcitx5 が入力メソッドとして構成されているか
  # （下記の service 定義と autostart 無効化で条件を揃えるため）
  fcitx5Managed = osConfig.i18n.inputMethod.enable && osConfig.i18n.inputMethod.type == "fcitx5";
in
{
  # handlr本体と xdg-open シムをユーザープロファイルに導入
  home.packages = [
    handlr
    xdg-open-handlr
  ];

  # ===========================================================================
  # XDGユーザーディレクトリ
  # ===========================================================================
  # デスクトップ、ダウンロード等の標準ディレクトリを自動作成
  xdg.userDirs = {
    enable = true;
    createDirectories = true;
    desktop = "$HOME/Desktop";
    download = "$HOME/Downloads";
    templates = "$HOME/Templates";
    publicShare = "$HOME/Public";
    documents = "$HOME/Documents";
    music = "$HOME/Music";
    pictures = "$HOME/Pictures";
    videos = "$HOME/Videos";
  };

  # ===========================================================================
  # デフォルトアプリケーション
  # ===========================================================================
  # ファイルタイプごとに使用するアプリケーションを指定
  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      # ターミナル
      "application/x-terminal-emulator" = "Alacritty.desktop";
      "x-scheme-handler/terminal" = "Alacritty.desktop";
      # ブラウザ（HTTPリンク、HTMLファイル）
      "text/html" = "google-chrome.desktop";
      "x-scheme-handler/http" = "google-chrome.desktop";
      "x-scheme-handler/https" = "google-chrome.desktop";
      "x-scheme-handler/about" = "google-chrome.desktop";
      "x-scheme-handler/unknown" = "google-chrome.desktop";
      # テキストファイル
      "text/plain" = "neovide.desktop";
      # qmpo（ディレクトリURIハンドラ）
      "x-scheme-handler/directory" = "qmpo.desktop";
    };
  };

  # ===========================================================================
  # デスクトップエントリ
  # ===========================================================================
  xdg.desktopEntries = {
    # qmpo: directory:// URIハンドラ
    qmpo = {
      name = "qmpo";
      comment = "Directory URI Handler";
      exec = "${qmpo.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/qmpo %u";
      terminal = false;
      noDisplay = true;
      mimeType = [ "x-scheme-handler/directory" ];
    };
  };

  # ===========================================================================
  # fcitx5設定（日本語入力）
  # ===========================================================================
  # 入力メソッドのプロファイル設定
  # USキーボード + Mozcの構成
  xdg.configFile."fcitx5/profile".text = ''
    [Groups/0]
    Name=デフォルト
    Default Layout=us
    DefaultIM=mozc

    [Groups/0/Items/0]
    Name=keyboard-us
    Layout=

    [Groups/0/Items/1]
    Name=mozc
    Layout=

    [GroupOrder]
    0=デフォルト
  '';

  # fcitx5の起動管理（systemd user service）
  # 既定の XDG autostart 起動には「COSMICセッションやcosmic-compが再起動しても
  # ユニットが active のまま残留し、fcitx5 が再起動されない」問題がある
  # （2026-08-15 にセッション終了・cosmic-comp クラッシュの2パターンで再現）。
  # systemd user service にして Restart=always を付けることで、fcitx5 が
  # Wayland 接続を失って終了するたびに自動で再起動されるようにする。
  systemd.user.services.fcitx5 = lib.mkIf fcitx5Managed {
    Unit = {
      Description = "Fcitx5 input method framework";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
      # コンポジタ停止中は再起動を繰り返すため、起動回数制限で
      # ユニットが failed に落ちないようにする
      StartLimitIntervalSec = 0;
    };
    Service = {
      # システム側 i18n.inputMethod が組んだ fcitx5-with-addons を使う
      # （アドオン構成を home 側で二重定義しないため）
      ExecStart = "${osConfig.i18n.inputMethod.package}/bin/fcitx5";
      Restart = "always";
      RestartSec = 2;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # システム側 (/etc/xdg/autostart) の org.fcitx.Fcitx5.desktop をユーザー側で
  # 上書きして無効化し、上記 service との二重起動を防ぐ
  xdg.configFile."autostart/org.fcitx.Fcitx5.desktop" = lib.mkIf fcitx5Managed {
    text = ''
      [Desktop Entry]
      Type=Application
      Name=Fcitx 5
      Hidden=true
    '';
  };

  # fcitx5のホットキー設定
  # Hangul（右 Alt の単押し）でオン、Hangul_Hanja（左 Alt の単押し）でオフ。単押しの変換は keyd が行う
  # （modules/profiles/workstation.nix の services.keyd）。Alt+Alt_R・Alt+Alt_L は、keyd を通らない入力
  # （keyd が止まっているときなど）のための控え。keyd を通ると Alt の間に Ctrl が挟まるので働かない。
  # ConsumeRedundantActivateKeys は、すでにオンのときの Hangul などを fcitx5 で止め、アプリに届けないため
  xdg.configFile."fcitx5/config".text = ''
    [Hotkey]
    EnumerateWithTriggerKeys=True
    ConsumeRedundantActivateKeys=True

    [Hotkey/TriggerKeys]
    0=Control+space

    [Hotkey/ActivateKeys]
    0=Hangul
    1=Alt+Alt_R

    [Hotkey/DeactivateKeys]
    0=Hangul_Hanja
    1=Alt+Alt_L

    [Behavior]
    ShareInputState=All
    PreeditEnabledByDefault=True
    ShowInputMethodInformation=True
  '';

  # ===========================================================================
  # GNOME Keyring（パスワード・認証情報管理）
  # ===========================================================================
  # VSCode、Git、SSH等の認証情報を安全に保存
  # libsecretを使用してアプリケーションから暗号化されたストレージにアクセス可能
  services.gnome-keyring = {
    enable = true;
    components = [
      "pkcs11" # 証明書・鍵の管理
      "secrets" # パスワード・シークレットの管理（VSCodeが使用）
      "ssh" # SSH鍵の管理
    ];
  };

  # ===========================================================================
  # COSMIC DE設定
  # ===========================================================================
  # System76製デスクトップ環境の設定ファイルを直接配置

  # ターミナルショートカットをAlacritty + Zellijに設定
  # WebBrowser(Super+B)はChromeを直接起動する。
  # COSMIC既定は `xdg-open http://` だが、xdg-open を handlr-regex に
  # 置き換えた結果、ホスト無しの裸 `http://` を handlr が無視して
  # ブラウザが開かなくなるため、直接起動に差し替える。
  xdg.configFile."cosmic/com.system76.CosmicSettings.Shortcuts/v1/system_actions".text = ''
    {
        Terminal: "alacritty -e local-zellij",
        WebBrowser: "google-chrome-stable",
    }
  '';

  # 自動タイリング有効化（ウィンドウを自動的にタイル状に配置）
  xdg.configFile."cosmic/com.system76.CosmicComp/v1/autotile".text = "true";
  # ワークスペースごとにタイリング状態を管理
  xdg.configFile."cosmic/com.system76.CosmicComp/v1/autotile_behavior".text = "PerWorkspace";
  # ワークスペースの動作設定
  xdg.configFile."cosmic/com.system76.CosmicComp/v1/workspaces".text = ''
    (
        workspace_mode: OutputBound,
        workspace_layout: Vertical,
    )
  '';

  # ===========================================================================
  # virt-manager
  # ===========================================================================
  # virt-manager の接続先を qemu:///system に固定する。virt-manager は既定の接続先を /usr/bin/qemu* などの
  # FHS の固定パスの有無で決める（virtManager/createconn.py の _default_uri）ので、NixOS では見つけられず
  # 「デフォルトのハイパーバイザーが検出できません」と出て、接続が無いまま起動する。session でなく system なのは、
  # VM と OVMF の設定（modules/profiles/workstation.nix）が libvirtd のシステムのデーモンの側にあるため。
  # uris は activation のたびに丸ごと書き戻すので、GUI の「接続を追加」で足した接続は次の rebuild で消える。
  # 残したい接続（qemu+ssh:// など）はここの uris に足す
  dconf.settings =
    lib.mkIf (osConfig.programs.virt-manager.enable && osConfig.virtualisation.libvirtd.enable)
      {
        "org/virt-manager/virt-manager/connections" = {
          autoconnect = [ "qemu:///system" ];
          uris = [ "qemu:///system" ];
        };
      };
}
